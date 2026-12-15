import { mkdir, open, readFile } from "node:fs/promises";
import { dirname } from "node:path";

import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

type Worktree = {
  id: string;
  path: string;
  feature: string;
  dirty: boolean;
  changed_files: number;
  ahead_main: number;
  behind_main: number;
  merged: boolean;
  saved: boolean;
  ignored_count: number;
};

type Report = {
  generated_at: string;
  last_sync_at?: string;
  counts: {
    recent: number;
    saved: number;
    dirty: number;
    unmerged: number;
    behind_main: number;
  };
  worktrees: Worktree[];
};

const ONE_DAY = 24 * 60 * 60 * 1000;
const stateFile =
  process.env.WORKTREE_FOCUS_STATE ?? `${process.env.HOME}/.context/worktree-focus.json`;
const cli = `${process.env.HOME}/.local/bin/worktree-focus`;

function status(item: Worktree): string {
  const parts = [];
  if (item.saved) parts.push("saved");
  if (item.dirty) parts.push(`dirty:${item.changed_files}`);
  if (item.ahead_main) parts.push(`↑${item.ahead_main}`);
  if (item.behind_main) parts.push(`↓${item.behind_main}`);
  if (item.merged && !item.dirty) parts.push("merged");
  return parts.join(", ") || "current";
}

async function runJson<T>(pi: ExtensionAPI, args: string[]): Promise<T> {
  const result = await pi.exec(cli, args, { timeout: 120_000 });
  if (!result.stdout.trim()) {
    throw new Error(result.stderr.trim() || `worktree-focus exited ${result.code}`);
  }
  return JSON.parse(result.stdout) as T;
}

function plainSummary(item: Worktree): string {
  const subject = item.feature.replace(/^[a-z]+(?:\([^)]*\))?!?:\s*/i, "");
  return `${subject.charAt(0).toUpperCase()}${subject.slice(1).replace(/\s+#\d+$/, "")}.`;
}

function isDailyReviewDue(lastSyncAt?: string): boolean {
  const lastSync = lastSyncAt ? Date.parse(lastSyncAt) : Number.NaN;
  return Number.isNaN(lastSync) || Date.now() - lastSync >= ONE_DAY;
}

async function automaticReviewDue(): Promise<boolean> {
  try {
    const state = JSON.parse(await readFile(stateFile, "utf8")) as { last_sync_at?: string };
    if (!isDailyReviewDue(state.last_sync_at)) return false;
  } catch {}

  try {
    await mkdir(dirname(stateFile), { recursive: true });
    const marker = await open(
      `${stateFile}.review-${new Date().toISOString().slice(0, 10)}`,
      "wx",
    );
    await marker.close();
    return true;
  } catch {
    return false;
  }
}

function askAgentToReview(pi: ExtensionAPI, report: Report): void {
  const worktrees = report.worktrees.map(
    (item) => `- ${item.id}: ${plainSummary(item)} [${status(item)}]`,
  );
  pi.sendMessage(
    {
      customType: "conductor-worktree-review",
      content: [
        {
          type: "text",
          text: [
            "Review every Conductor worktree below for me. Explain what each feature is, call out dirty files or divergence from main, and recommend which ones deserve saving in ~/.context. Be concise but do not skip any worktree.",
            "",
            ...worktrees,
          ].join("\n"),
        },
      ],
      display: false,
      details: { generated_at: report.generated_at },
    },
    { deliverAs: "nextTurn", triggerTurn: true },
  );
}



async function dismiss(pi: ExtensionAPI, items: Worktree[]): Promise<void> {
  for (const item of items) {
    await pi.exec(cli, ["dismiss", item.path], { timeout: 30_000 });
  }
}
async function review(pi: ExtensionAPI, ctx: ExtensionContext, interactive = false): Promise<void> {
  let report: Report;
  try {
    report = await runJson<Report>(pi, ["report", "--json"]);
    if (interactive || isDailyReviewDue(report.last_sync_at)) {
      await runJson(pi, ["sync", "--json"]);
      report = await runJson<Report>(pi, ["report", "--json"]);
    } else {
      return;
    }
  } catch (error) {
    pi.logger.warn("worktree-focus scan failed", { error });
    ctx.ui.notify(`Worktree scan failed: ${error instanceof Error ? error.message : String(error)}`, "warning");
    return;
  }

  askAgentToReview(pi, report);
  if (!interactive || !ctx.ui.askDialog) return;

  const candidates = report.worktrees.filter(
    (item) => !item.saved && item.ignored_count < 2 && (item.dirty || item.ahead_main > 0),
  );
  const answers = await ctx.ui.askDialog([
    {
      id: "save",
      header: "Keep on radar",
      question: "Which worktrees should I remember in ~/.context?",
      multi: true,
      options: candidates.map((item) => ({
        label: item.id,
        description: `${plainSummary(item)} ${status(item)}`,
      })),
    },
  ]);
  if (!answers || answers.kind !== "submit") return;
  const selected = answers.results.find((answer) => answer.id === "save")?.selectedOptions ?? [];
  await dismiss(pi, candidates.filter((item) => !selected.includes(item.id)));
  for (const id of selected) {
    const item = candidates.find((candidate) => candidate.id === id);
    if (item) await pi.exec(cli, ["save", item.path, item.feature], { timeout: 30_000 });
  }
  if (selected.length) {
    ctx.ui.notify(`Saved ${selected.length} feature${selected.length === 1 ? "" : "s"} in ~/.context.`, "info");
  }
}

export default function worktreeFocus(pi: ExtensionAPI): void {
  pi.setLabel("Conductor Worktree Focus");

  pi.on("session_start", async (_event, ctx) => {
    if (ctx.hasUI && (await automaticReviewDue())) await review(pi, ctx);
  });

  pi.registerCommand("worktrees", {
    description: "Review and explain Conductor worktrees",
    handler: async (_args, ctx) => review(pi, ctx, true),
  });
}

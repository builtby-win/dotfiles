// Thin OMP adapter over the `orchestrate` skill CLI (single source of truth for
// child spawn / wait / read / send / list / merge / close across Rex, Herdr, tmux,
// and headless backends). This file only shells out to the CLI; it never touches
// harness credentials, worktrees, or agent-hooks directly.
// @ts-nocheck

import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import path from "node:path";

const text = (t, details) => ({ content: [{ type: "text", text: t }], details });

const resolveCli = () => {
  const candidates = [
    process.env.ORCHESTRATE_BIN,
    path.join(homedir(), ".local/bin/orchestrate"),
    path.join(homedir(), ".agents/skills/orchestrate/bin/orchestrate"),
    path.join(homedir(), ".claude/skills/orchestrate/bin/orchestrate"),
    path.join(homedir(), ".codex/skills/orchestrate/bin/orchestrate"),
  ].filter(Boolean);
  const found = candidates.find((p) => existsSync(p));
  if (!found) {
    throw new Error("orchestrate CLI not found; install the orchestrate skill (or set ORCHESTRATE_BIN).");
  }
  return found;
};

const resolveNode = () => {
  const candidates = [process.env.ORCHESTRATE_NODE, path.join(homedir(), ".local/bin/node"), "node"].filter(Boolean);
  return candidates.find((p) => p === "node" || existsSync(p));
};

const run = (cmd, args, { cwd, signal } = {}) =>
  new Promise((resolve) => {
    const child = spawn(cmd, args, { cwd, signal, stdio: ["ignore", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (d) => {
      stdout += d;
    });
    child.stderr.on("data", (d) => {
      stderr += d;
    });
    child.on("error", (err) =>
      resolve({ code: null, stdout, stderr: err.message, aborted: err.name === "AbortError" || Boolean(signal?.aborted) }),
    );
    child.on("close", (code) => resolve({ code, stdout, stderr, aborted: Boolean(signal?.aborted) }));
  });

const runCli = (args, opts) => run(resolveNode(), [resolveCli(), ...args], opts);

const cliJson = async (args, opts) => {
  const out = await runCli([...args, "--json"], opts);
  if (out.aborted) throw new Error("aborted");
  if (out.code !== 0) {
    throw new Error(out.stderr.trim() || out.stdout.trim() || `orchestrate ${args[0]} failed (${out.code})`);
  }
  try {
    return JSON.parse(out.stdout);
  } catch {
    throw new Error(`orchestrate ${args[0]} returned invalid JSON: ${out.stdout.slice(0, 200)}`);
  }
};

export default function (pi) {
  const z = pi.zod;

  pi.registerTool({
    name: "child_spawn",
    label: "Child Spawn",
    description:
      "Start an isolated child agent in its own git worktree (branch child/<name>) via the orchestrate CLI; returns immediately. The child runs non-interactively with YOLO flags in an unfocused Rex/Herdr/tmux window (or headless), with agent hooks and Back2Vibing disabled for the child, and is told to commit its work. Children cannot spawn children. Give a self-contained prompt; follow with child_wait.",
    parameters: z.object({
      harness: z.string().describe("agent-hooks harness id: omp, claude-code, codex, gemini-cli, muse, antigravity, opencode, cursor, pi, ..."),
      prompt: z.string().describe("Self-contained task; the child has no access to this conversation."),
      name: z.string().optional().describe("Short unique child name. Default: <harness>-<random>."),
      model: z.string().optional().describe("Model id the harness reports (agent-hooks models)."),
      base: z.string().optional().describe("Base ref for the child branch. Default: current HEAD."),
      cwd: z.string().optional().describe("Repo to branch from. Default: session cwd."),
    }),
    async execute(_id, params, signal, _onUpdate, ctx) {
      const repo = params.cwd ?? ctx?.cwd ?? process.cwd();
      const args = ["spawn", "--harness", params.harness, "--prompt", params.prompt, "--cwd", repo];
      if (params.name) args.push("--name", params.name);
      if (params.model) args.push("--model", params.model);
      if (params.base) args.push("--base", params.base);
      const result = await cliJson(args, { signal });
      return text(result.message, result);
    },
  });

  pi.registerTool({
    name: "child_wait",
    label: "Child Wait",
    description:
      "Block until child agents finish (process exit: done/failed). any=true (default) returns when the first finishes; any=false waits for all. Aborting cancels only the wait, never the children.",
    parameters: z.object({
      names: z.array(z.string()).min(1),
      any: z.boolean().optional(),
      timeout_ms: z.number().optional().describe("Default 600000."),
    }),
    async execute(_id, params, signal) {
      const args = ["wait", ...params.names];
      if (params.any !== false) args.push("--any");
      if (params.timeout_ms !== undefined) args.push("--timeout", String(params.timeout_ms / 1000));
      let result;
      try {
        result = await cliJson(args, { signal });
      } catch (err) {
        if (signal?.aborted) throw new Error("wait cancelled; children keep running");
        throw err;
      }
      const children = result.children;
      const out = children
        .map((c) => `## ${c.name}: ${c.status}${c.tail ? `\n${c.tail.trimEnd()}` : ""}`)
        .join("\n\n");
      return text(out, {
        children: children.map(({ name, status }) => ({ name, status })),
        timed_out: result.timed_out,
      });
    },
  });

  pi.registerTool({
    name: "child_read",
    label: "Child Read",
    description: "Read the last N lines of a child's captured output log (default 40).",
    parameters: z.object({ name: z.string(), lines: z.number().optional() }),
    async execute(_id, params, signal) {
      const out = await runCli(["read", params.name, "--lines", String(params.lines ?? 40)], { signal });
      if (out.aborted) throw new Error("aborted");
      if (out.code !== 0) throw new Error(out.stderr.trim() || out.stdout.trim() || "orchestrate read failed");
      return text(out.stdout);
    },
  });

  pi.registerTool({
    name: "child_send",
    label: "Child Send",
    description:
      "Start a follow-up turn in a finished child's worktree/branch (fresh non-interactive process; include full context). Rejected while the child is still running; wait first.",
    parameters: z.object({ name: z.string(), text: z.string() }),
    async execute(_id, params, signal) {
      const result = await cliJson(["send", params.name, "--prompt", params.text], { signal });
      return text(result.message, result);
    },
  });

  pi.registerTool({
    name: "child_list",
    label: "Child List",
    description: "List known children with status, harness, branch, and worktree path.",
    parameters: z.object({}),
    async execute() {
      const result = await cliJson(["list"]);
      const rows = result.children;
      const out = rows.map((r) => `${r.name}\t${r.status}\t${r.harness}\t${r.branch}`).join("\n") || "no children";
      return text(out, { children: rows });
    },
  });

  pi.registerTool({
    name: "child_merge",
    label: "Child Merge",
    description:
      "Merge a finished child's branch into its source repo with `git merge --no-ff`. Refuses if the child is running or has uncommitted changes. On conflict the merge is aborted and the conflicting files are returned.",
    parameters: z.object({ name: z.string() }),
    async execute(_id, params, signal) {
      const result = await cliJson(["merge", params.name], { signal });
      return text(result.message, { merged: result.merged, reason: result.reason, files: result.files });
    },
  });

  pi.registerTool({
    name: "child_close",
    label: "Child Close",
    description:
      "Stop a child: close its window/workspace, remove its worktree, and forget it. Committed work stays on the branch. Refuses if the worktree has uncommitted or untracked changes unless discard_uncommitted=true.",
    parameters: z.object({
      name: z.string(),
      discard_uncommitted: z.boolean().optional().describe("Destructive: delete uncommitted and untracked files in the child worktree."),
    }),
    async execute(_id, params, signal) {
      const args = ["close", params.name];
      if (params.discard_uncommitted) args.push("--discard");
      const result = await cliJson(args, { signal });
      return text(result.message, { closed: result.closed, reason: result.reason });
    },
  });
}

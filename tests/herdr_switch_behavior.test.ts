import { afterAll, afterEach, describe, expect, it } from "vitest";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "fs";
import { join } from "path";
import { tmpdir } from "os";
import { spawn, spawnSync, type ChildProcess } from "child_process";

const switchScriptPath = join(
  process.cwd(),
  "chezmoi/dot_local/bin/executable_herdr-switch",
);
const switchScript = readFileSync(switchScriptPath, "utf-8");

// The search scope is read out of the script itself so this test cannot keep
// passing after the fzf flags regress.
const fzfSearchFlags: string[] = [
  ...switchScript.matchAll(/--(with-)?nth=([0-9.,]+)/g),
].map(([, withNth, value]) => `--${withNth ?? ""}nth=${value}`);

const FAKE_SNAPSHOT = {
  result: {
    snapshot: {
      focused_pane_id: "",
      focused_workspace_id: "",
      workspaces: [
        { workspace_id: "wA", label: "import-magic-ios", number: 1 },
        { workspace_id: "wB", label: "private-bissau-v2", number: 9 },
      ],
      panes: [
        {
          pane_id: "wA:p1",
          workspace_id: "wA",
          tab_id: "wA:t1",
          cwd: "/Users/tester/builtby.win/projects/import-magic-ios",
          terminal_title_stripped: "import-magic-ios",
          agent_status: "working",
        },
        {
          pane_id: "wB:p1",
          workspace_id: "wB",
          tab_id: "wB:t1",
          cwd: "/Users/tester/conductor/workspaces/private/bissau-v2/apps/back2vibing",
          terminal_title_stripped: "PR review in nested back2vibing",
          agent_status: "done",
        },
      ],
    },
  },
};

const FAKE_SERVER = `import json, socket, sys

path, expected = sys.argv[1], json.loads(sys.argv[2])
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
server.bind(path)
server.listen(8)
while True:
    try:
        client, _ = server.accept()
    except OSError:
        break
    with client:
        client.recv(65536)
        client.sendall((json.dumps(expected) + "\\n").encode())
`;

describe.skipIf(process.platform === "win32")("herdr-switch picker search", () => {
  const tempDirs: string[] = [];
  const servers: ChildProcess[] = [];

  afterEach(() => {
    for (const server of servers.splice(0)) server.kill();
    while (tempDirs.length > 0) rmSync(tempDirs.pop()!, { force: true, recursive: true });
  });

  afterAll(() => {
    for (const server of servers) server.kill();
  });

  function runRows(focusTs: Record<string, number> = {}, mode = "--now") {
    const fixtureDir = mkdtempSync(join(tmpdir(), "herdr-switch-"));
    tempDirs.push(fixtureDir);

    // ensure_tracker() short-circuits on a live pid, so no daemon is spawned.
    const stateDir = join(fixtureDir, "state", "herdr-switch");
    mkdirSync(stateDir, { recursive: true });
    writeFileSync(join(stateDir, "tracker.pid"), String(process.pid), "utf-8");
    writeFileSync(join(stateDir, "recent.json"), JSON.stringify(focusTs), "utf-8");

    const socketPath = join(fixtureDir, "herdr.sock");
    const serverPath = join(fixtureDir, "server.py");
    writeFileSync(serverPath, FAKE_SERVER, "utf-8");
    const server = spawn(
      "python3",
      [serverPath, socketPath, JSON.stringify(FAKE_SNAPSHOT)],
      { stdio: ["ignore", "ignore", "ignore"] },
    );
    servers.push(server);

    for (let waited = 0; !existsSync(socketPath) && waited < 100; waited += 1) {
      spawnSync("sleep", ["0.05"]);
    }
    expect(existsSync(socketPath)).toBe(true);

    const run = spawnSync("sh", [switchScriptPath, mode], {
      encoding: "utf-8",
      env: {
        ...process.env,
        HOME: fixtureDir,
        XDG_STATE_HOME: join(fixtureDir, "state"),
        HERDR_SOCKET_PATH: socketPath,
        HERDR_BIN_PATH: join(fixtureDir, "no-such-herdr"),
        HERDR_PANE_ID: "",
        HERDR_WORKSPACE_ID: "",
      },
    });
    expect(run.stderr).toBe("");
    expect(run.status).toBe(0);
    return run.stdout;
  }

  function filterRows(rows: string, query: string, deep = false) {
    // Deep search is what the tab binding switches to: change-nth(2..).
    const flags = deep
      ? fzfSearchFlags.map((flag) => (flag.startsWith("--nth=") ? "--nth=2.." : flag))
      : fzfSearchFlags;
    const result = spawnSync(
      "fzf",
      ["--delimiter=\t", ...flags, "--header-lines=1", "--filter", query],
      { input: rows, encoding: "utf-8" },
    );
    return result.stdout.split("\n").filter(Boolean);
  }

  function workspaceIdsIn(hits: string[]) {
    return hits.map((hit) => hit.split("\t")[2]);
  }

  it("lists one pane row per workspace under a header row, after the tools row", () => {
    const rows = runRows().trimEnd().split("\n");
    expect(rows).toHaveLength(4);
    expect(rows[0]).toContain("WORKSPACE");
    expect(rows[0]).toContain("DETAIL");
    expect(rows[1].startsWith("action\t__tools__")).toBe(true);
    expect(rows.filter((row) => row.startsWith("pane\t"))).toHaveLength(2);
  });

  it("lists the most recently focused workspace first regardless of status", () => {
    // wB is done with the HIGHER workspace number (9 vs 1); wA is working.
    // wB was focused more recently, so it floats above the working workspace.
    const now = Date.now() / 1000;
    const rows = runRows({ "space:wA": now - 100, "space:wB": now }).trimEnd().split("\n");
    expect(rows[2].split("\t")[1]).toBe("wB:p1");
  });

  it("breaks focus ties by workspace number", () => {
    // No focus history anywhere: equal recency falls through to workspace
    // number, so wA (1) outranks wB (9).
    const rows = runRows().trimEnd().split("\n");
    expect(rows[2].split("\t")[1]).toBe("wA:p1");
  });

  it("finds a workspace by its label", () => {
    expect(workspaceIdsIn(filterRows(runRows(), "import-magic-ios"))).toEqual(["wA"]);
  });

  it("finds a workspace by a folder that only appears in its cwd via deep search", () => {
    // "conductor" is in no label, title or branch; only the detail column
    // carries it, so the default workspace-name search must skip it and the
    // tab-bound deep search (nth 2..) must find it.
    const rows = runRows();
    expect(workspaceIdsIn(filterRows(rows, "conductor"))).toEqual([]);
    expect(workspaceIdsIn(filterRows(rows, "conductor", true))).toContain("wB");
  });

  it("searches workspace names by default and widens on tab", () => {
    expect(fzfSearchFlags).toContain("--with-nth=4..");
    expect(fzfSearchFlags).toContain("--nth=2");
    expect(switchScript).toContain("change-nth(2..)");
    expect(switchScript).toContain("change-nth(2)");
  });
});

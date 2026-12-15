import { afterEach, describe, expect, it } from "vitest";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  writeFileSync,
} from "fs";
import { join } from "path";
import { tmpdir } from "os";
import { spawn, spawnSync, type ChildProcess } from "child_process";

const scriptPath = join(
  process.cwd(),
  "chezmoi/dot_local/bin/executable_herdr-new-workspace",
);

// A socket server so the snapshot must come from the socket API, plus stubs for
// the two binaries the script shells out to: herdr (mutations) and zoxide.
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

// Drives the real fzf picker in a pty as a list of steps: "+text" types into
// the query, "~text" answers a line prompt (text plus enter), and "!enter" /
// "!esc" / "!ctrl-n" / "!ctrl-o" presses a key. Each write is separate, because
// fzf reads one write as a burst and can accept before the text before it has
// been applied.
const PTY_DRIVER = `import fcntl, os, pty, select, signal, struct, sys, termios, time

script, cwd, caller = sys.argv[1:4]
script_args = os.environ.get("DRIVER_SCRIPT_ARGS", "").split()
keys = {"!enter": b"\\r", "!esc": b"\\x1b", "!ctrl-n": b"\\x0e", "!ctrl-o": b"\\x0f"}
def step(raw):
    if raw.startswith("+"):
        return raw[1:].encode()
    if raw.startswith("~"):
        return raw[1:].encode() + b"\\r"
    return keys[raw]

steps = [step(raw) for raw in sys.argv[4:]]
env = dict(os.environ)
env["HERDR_ACTIVE_PANE_CWD"] = cwd
env["HERDR_ACTIVE_WORKSPACE_ID"] = caller
env.pop("HERDR_PANE_ID", None)

pid, primary = pty.fork()
if pid == 0:
    os.execve(sys.executable, [sys.executable, script, *script_args], env)
fcntl.ioctl(primary, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))

out = b""
start = time.time()
index = 0
next_at = start + 1.4
deadline = start + 30
while time.time() < deadline:
    ready, _, _ = select.select([primary], [], [], 0.02)
    if ready:
        try:
            chunk = os.read(primary, 65536)
        except OSError:
            break
        if not chunk:
            break
        out += chunk
    if index < len(steps) and time.time() >= next_at:
        os.write(primary, steps[index])
        index += 1
        next_at = time.time() + 1.0
    if os.waitpid(pid, os.WNOHANG)[0]:
        break
else:
    os.kill(pid, signal.SIGKILL)
try:
    os.waitpid(pid, 0)
except ChildProcessError:
    pass
sys.stdout.write(out.decode(errors="replace"))
`;

describe.skipIf(process.platform === "win32")("herdr-new-workspace picker", () => {
  const tempDirs: string[] = [];
  const servers: ChildProcess[] = [];

  afterEach(() => {
    for (const server of servers.splice(0)) server.kill();
    while (tempDirs.length > 0) rmSync(tempDirs.pop()!, { force: true, recursive: true });
  });

  type Row = { kind: string; target: string; name: string; context: string; detail: string };
  type Fixture = {
    tempDir: string;
    root: string;
    nested: string;
    scratch: string;
    elsewhere: string;
    free: string;
    visited: string;
    feature: string;
  };

  // root is claimed by w1 (the caller) and w2, nested is a pane cwd inside w1,
  // visited is only ever a pane cwd, elsewhere is w3, feature is a worktree-like
  // checkout of w4, scratch is a plain zoxide directory, free is claimed by
  // nothing at all.
  function fixture(focused = "w1"): Fixture {
    const tempDir = realpathSync(mkdtempSync(join(tmpdir(), "herdr-new-workspace-")));
    tempDirs.push(tempDir);
    const directories = {
      root: join(tempDir, "dotfiles"),
      nested: join(tempDir, "dotfiles", "apps", "site"),
      scratch: join(tempDir, "scratch"),
      elsewhere: join(tempDir, "elsewhere"),
      free: join(tempDir, "free"),
      visited: join(tempDir, "visited", "inner"),
      feature: join(tempDir, "work", "private", ".worktrees", "feature"),
    };
    for (const directory of Object.values(directories)) mkdirSync(directory, { recursive: true });

    const snapshot = {
      result: {
        snapshot: {
          focused_pane_id: `${focused}:p1`,
          focused_workspace_id: focused,
          workspaces: [
            { workspace_id: "w1", label: "dotfiles", number: 1, focused: focused === "w1" },
            { workspace_id: "w2", label: "dotfiles-again", number: 5, focused: focused === "w2" },
            { workspace_id: "w3", label: "elsewhere", number: 3, focused: focused === "w3" },
            { workspace_id: "w4", label: "feature", number: 4, focused: focused === "w4" },
          ],
          panes: [
            { pane_id: "w1:p1", workspace_id: "w1", cwd: directories.root },
            { pane_id: "w1:p2", workspace_id: "w1", cwd: directories.nested },
            { pane_id: "w2:p1", workspace_id: "w2", cwd: directories.root },
            { pane_id: "w2:p2", workspace_id: "w2", cwd: directories.visited },
            { pane_id: "w3:p1", workspace_id: "w3", cwd: directories.elsewhere },
            { pane_id: "w4:p1", workspace_id: "w4", cwd: directories.feature },
          ],
        },
      },
    };

    const stub = (name: string, body: string) => {
      const path = join(tempDir, name);
      writeFileSync(path, body, "utf-8");
      chmodSync(path, 0o755);
      return path;
    };
    stub(
      "herdr",
      `#!/bin/sh\nprintf '%s\\n' "$*" >> "${tempDir}/calls.log"\nprintf '{"result":{}}\\n'\n`,
    );
    stub("zoxide", `#!/bin/sh\nprintf '%s\\n' "${directories.nested}" "${directories.scratch}"\n`);

    const socketPath = join(tempDir, "herdr.sock");
    const serverPath = join(tempDir, "server.py");
    writeFileSync(serverPath, FAKE_SERVER, "utf-8");
    const server = spawn("python3", [serverPath, socketPath, JSON.stringify(snapshot)], {
      stdio: ["ignore", "ignore", "ignore"],
    });
    servers.push(server);
    for (let waited = 0; !existsSync(socketPath) && waited < 100; waited += 1) {
      spawnSync("sleep", ["0.05"]);
    }
    expect(existsSync(socketPath)).toBe(true);

    // Last focus times: ordering, and the MRU source for pane directories.
    const stateDir = join(tempDir, "state", "herdr-switch");
    mkdirSync(stateDir, { recursive: true });
    writeFileSync(
      join(stateDir, "recent.json"),
      JSON.stringify({ "space:w2": 200, "space:w1": 100, "pane:w2:p2": 150 }),
      "utf-8",
    );

    return { tempDir, ...directories };
  }

  function environment(tempDir: string, cwd: string, caller: string): NodeJS.ProcessEnv {
    return {
      ...process.env,
      HOME: tempDir,
      XDG_STATE_HOME: join(tempDir, "state"),
      HERDR_SOCKET_PATH: join(tempDir, "herdr.sock"),
      HERDR_BIN_PATH: join(tempDir, "herdr"),
      ZOXIDE_BIN: join(tempDir, "zoxide"),
      HERDR_ACTIVE_PANE_CWD: cwd,
      HERDR_ACTIVE_WORKSPACE_ID: caller,
      HERDR_PANE_ID: "",
    };
  }

  function runScript(
    tempDir: string,
    args: string[],
    options: { cwd: string; caller?: string; extraEnv?: Record<string, string> },
  ): { output: string; calls: string[] } {
    const callsLog = join(tempDir, "calls.log");
    writeFileSync(callsLog, "", "utf-8");
    const run = spawnSync("python3", [scriptPath, ...args], {
      encoding: "utf-8",
      env: {
        ...environment(tempDir, options.cwd, options.caller ?? "w1"),
        ...options.extraEnv,
      },
    });
    return {
      output: `${run.stdout}${run.stderr}`,
      calls: readFileSync(callsLog, "utf-8").split("\n").filter(Boolean),
    };
  }

  // Rows are two hidden id fields plus one padded, space-aligned display field.
  function rowsOf(output: string): Row[] {
    return output
      .trimEnd()
      .split("\n")
      .filter(Boolean)
      .map((line) => {
        const [kind, target, ...rest] = line.split("\t");
        const [name, context = "", detail = ""] = rest.join("\t").trim().split(/\s{2,}/);
        return { kind, target, name, context, detail };
      });
  }

  function plain(text: string): string {
    return text.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "");
  }

  function pickInPty(
    fixture: Fixture,
    steps: string[],
    options: { cwd?: string; caller?: string; extraArgs?: string[] } = {},
  ): { output: string; calls: string[] } {
    const callsLog = join(fixture.tempDir, "calls.log");
    writeFileSync(callsLog, "", "utf-8");
    const driverPath = join(fixture.tempDir, "driver.py");
    writeFileSync(driverPath, PTY_DRIVER, "utf-8");
    const cwd = options.cwd || fixture.root;
    const run = spawnSync(
      "python3",
      [driverPath, scriptPath, cwd, options.caller ?? "w1", ...steps],
      {
        encoding: "utf-8",
        env: {
          ...environment(fixture.tempDir, cwd, options.caller ?? "w1"),
          DRIVER_SCRIPT_ARGS: (options.extraArgs ?? []).join(" "),
        },
      },
    );
    expect(run.stderr).toBe("");
    return {
      output: plain(run.stdout),
      calls: readFileSync(callsLog, "utf-8").split("\n").filter(Boolean),
    };
  }

  function reload(tempDir: string, query: string, cwd: string, cacheRows: string) {
    const cache = join(tempDir, "rows.tsv");
    writeFileSync(cache, `${cacheRows}\n`, "utf-8");
    return runScript(tempDir, ["--reload", query], {
      cwd,
      extraEnv: { HERDR_NEW_WORKSPACE_ROWS: cache },
    });
  }

  it("lists the workspace here, a way to open another, then other workspaces", () => {
    const fixturePaths = fixture();
    const { output } = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.root });
    expect(rowsOf(output)).toEqual([
      { kind: "space", target: "w1", name: "↪ dotfiles", context: "~", detail: "current" },
      { kind: "dir", target: fixturePaths.root, name: "+ another workspace here", context: "~", detail: "" },
      { kind: "space", target: "w2", name: "↪ dotfiles-again", context: "~", detail: "" },
      { kind: "space", target: "w4", name: "↪ feature", context: "~/work/private", detail: "" },
      { kind: "space", target: "w3", name: "↪ elsewhere", context: "~", detail: "" },
      // Directories panes have cd'd into come from the MRU state, before zoxide.
      { kind: "dir", target: fixturePaths.visited, name: "+ inner", context: "~/visited", detail: "" },
      { kind: "dir", target: fixturePaths.nested, name: "+ site", context: "~/dotfiles/apps", detail: "" },
      { kind: "dir", target: fixturePaths.scratch, name: "+ scratch", context: "~", detail: "" },
    ]);
  });

  it("compresses worktree paths to the checkout that contains them", () => {
    const fixturePaths = fixture();
    const { output } = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.free });
    const feature = rowsOf(output).find((row) => row.target === "w4");
    // ~/work/private/.worktrees/feature shows as ~/work/private, not the checkout.
    expect(feature).toEqual({
      kind: "space",
      target: "w4",
      name: "↪ feature",
      context: "~/work/private",
      detail: "",
    });
  });

  it("lists root repos on disk before history dirs, roots first", () => {
    const fixturePaths = fixture();
    const oneLevel = join(fixturePaths.tempDir, "builtby.win", "alpha");
    const twoLevel = join(fixturePaths.tempDir, "builtby.win", "private", "beta");
    mkdirSync(oneLevel, { recursive: true });
    mkdirSync(twoLevel, { recursive: true });
    spawnSync("git", ["init", "-q", oneLevel]);
    spawnSync("git", ["init", "-q", twoLevel]);
    const { output } = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.free });
    const rows = rowsOf(output);
    const oneIdx = rows.findIndex((row) => row.target === realpathSync(oneLevel));
    const twoIdx = rows.findIndex((row) => row.target === realpathSync(twoLevel));
    expect(oneIdx).toBeGreaterThan(-1);
    expect(twoIdx).toBeGreaterThan(-1);
    // Root repos outrank pane-history and zoxide directories.
    const visitedIdx = rows.findIndex((row) => row.target === fixturePaths.visited);
    expect(oneIdx).toBeLessThan(visitedIdx);
    expect(twoIdx).toBeLessThan(visitedIdx);
  });

  it("ranks the root workspace above nested dirs for a repo name", () => {
    const fixturePaths = fixture();
    const script = readFileSync(scriptPath, "utf-8");
    // Path scoring bonuses trailing segments, so "+ site ~/dotfiles/apps"
    // used to outrank the "dotfiles" root itself; default scoring keeps the
    // label/begin match (the root workspace) on top.
    expect(script).toContain("--scheme=default");
    expect(script).not.toContain("--scheme=path");
    const { output } = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.free });
    const filter = spawnSync(
      "fzf",
      [
        "--delimiter=\t",
        "--with-nth=3..",
        "--scheme=default",
        "--tiebreak=begin,chunk,length,index",
        "--filter",
        "dotfiles",
      ],
      { input: output, encoding: "utf-8" },
    );
    const hits = filter.stdout.split("\n").filter(Boolean);
    expect(hits.length).toBeGreaterThan(1);
    expect(hits[0].split("\t")[0]).toBe("space");
    expect(hits[hits.length - 1].split("\t")[0]).toBe("dir");
  });

  it("offers to open a workspace when nothing roots at the directory", () => {
    const fixturePaths = fixture();
    const { output } = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.nested });
    const rows = rowsOf(output);
    expect(rows[0]).toEqual({
      kind: "dir",
      target: fixturePaths.nested,
      name: "+ new workspace here",
      context: "~/dotfiles/apps",
      detail: "",
    });
    // The directory is offered once, even though zoxide and a pane also know it.
    expect(rows.filter((row) => row.target === fixturePaths.nested)).toHaveLength(1);
    // Workspaces stay reachable from anywhere.
    expect(rows).toContainEqual({
      kind: "space",
      target: "w1",
      name: "↪ dotfiles",
      context: "~",
      detail: "current",
    });
  });

  it("never claims a directory that is only open as a nested pane", () => {
    const fixturePaths = fixture();
    const { output } = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.root });
    const rows = rowsOf(output);
    expect(rows.filter((row) => row.target === fixturePaths.nested)).toEqual([
      { kind: "dir", target: fixturePaths.nested, name: "+ site", context: "~/dotfiles/apps", detail: "" },
    ]);
  });

  it("switches to a workspace without creating one", () => {
    const fixturePaths = fixture();
    const { output, calls } = runScript(fixturePaths.tempDir, ["--select", "space:w2"], {
      cwd: fixturePaths.root,
    });
    expect(output).toBe("");
    expect(calls).toEqual(["workspace focus w2"]);
  });

  it("opens a workspace in a directory", () => {
    const fixturePaths = fixture();
    const { calls } = runScript(fixturePaths.tempDir, ["--select", `dir:${fixturePaths.scratch}`], {
      cwd: fixturePaths.root,
    });
    expect(calls).toEqual([`workspace create --focus --cwd ${fixturePaths.scratch}`]);
  });

  it("reuses the workspace rooted at a typed directory", () => {
    const fixturePaths = fixture();
    const { calls } = runScript(fixturePaths.tempDir, ["--query", fixturePaths.root], {
      cwd: fixturePaths.scratch,
    });
    expect(calls).toEqual(["workspace focus w1"]);
  });

  it("opens a workspace for a typed directory that has no workspace", () => {
    const fixturePaths = fixture();
    const { calls } = runScript(fixturePaths.tempDir, ["--query", fixturePaths.scratch], {
      cwd: fixturePaths.free,
    });
    expect(calls).toEqual([`workspace create --focus --cwd ${fixturePaths.scratch}`]);
  });

  it("treats a typed name as a workspace name in the active directory", () => {
    const fixturePaths = fixture();
    const { calls } = runScript(fixturePaths.tempDir, ["--query", "my scratch_idea"], {
      cwd: fixturePaths.free,
    });
    expect(calls).toEqual([
      `workspace create --focus --cwd ${fixturePaths.free} --label my-scratch-idea`,
    ]);
  });

  it("falls back to reuse when there is no terminal to pick with", () => {
    const fixturePaths = fixture();
    const rooted = runScript(fixturePaths.tempDir, [], { cwd: fixturePaths.root });
    expect(rooted.calls).toEqual(["workspace focus w1"]);

    const unrooted = runScript(fixturePaths.tempDir, [], { cwd: fixturePaths.nested });
    expect(unrooted.calls).toEqual([`workspace create --focus --cwd ${fixturePaths.nested}`]);
  });

  it("shows what a typed name would do, without touching other rows", () => {
    const fixturePaths = fixture();
    const listed = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.root });
    const rows = reload(fixturePaths.tempDir, "snoopy is big", fixturePaths.root, listed.output.trimEnd());
    expect(rows.calls).toEqual([]);
    const base = rowsOf(listed.output);
    const emitted = rowsOf(rows.output);
    expect(emitted.slice(0, base.length)).toEqual(base);
    expect(emitted.slice(base.length)).toEqual([
      {
        kind: "name",
        target: "snoopy-is-big",
        name: '✎ new workspace "snoopy-is-big"',
        context: "~",
        detail: "",
      },
    ]);
  });

  it("shows a typed directory as the workspace it would open or switch to", () => {
    const fixturePaths = fixture();
    const listed = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.root });
    const opener = reload(
      fixturePaths.tempDir,
      fixturePaths.scratch,
      fixturePaths.root,
      listed.output.trimEnd(),
    );
    expect(rowsOf(opener.output).pop()).toEqual({
      kind: "dir",
      target: fixturePaths.scratch,
      name: "+ open workspace in scratch",
      context: "~",
      detail: "",
    });

    const alreadyOpen = reload(
      fixturePaths.tempDir,
      fixturePaths.root,
      fixturePaths.free,
      listed.output.trimEnd(),
    );
    expect(rowsOf(alreadyOpen.output).pop()).toEqual({
      kind: "space",
      target: "w1",
      name: "↪ switch to dotfiles",
      context: "~",
      detail: "",
    });
  });

  it("appends the query row after the cached rows even when they match", () => {
    const fixturePaths = fixture();
    const listed = runScript(fixturePaths.tempDir, ["--list"], { cwd: fixturePaths.root });
    const base = rowsOf(listed.output);
    const rows = reload(
      fixturePaths.tempDir,
      "scratch",
      fixturePaths.root,
      listed.output.trimEnd(),
    );
    // "scratch" is not a directory next to ~/dotfiles, so it reads as a name.
    expect(rowsOf(rows.output)).toEqual([
      ...base,
      { kind: "name", target: "scratch", name: '✎ new workspace "scratch"', context: "~", detail: "" },
    ]);
  });

  it("names a workspace opened in a chosen directory", () => {
    const fixturePaths = fixture();
    const { calls } = runScript(
      fixturePaths.tempDir,
      ["--select", `dir:${fixturePaths.scratch}`, "--name", "snoopy"],
      { cwd: fixturePaths.root },
    );
    expect(calls).toEqual([
      `workspace create --focus --cwd ${fixturePaths.scratch} --label snoopy`,
    ]);
  });

  it("names a workspace instead of switching to the workspace already there", () => {
    const fixturePaths = fixture();
    const { calls } = runScript(
      fixturePaths.tempDir,
      ["--select", "space:w1", "--name", "snoopy"],
      { cwd: fixturePaths.free },
    );
    expect(calls).toEqual([`workspace create --focus --cwd ${fixturePaths.root} --label snoopy`]);
  });

  it("picks a directory from the real fzf list and opens a workspace there", () => {
    const fixturePaths = fixture();
    const pick = pickInPty(fixturePaths, ["+scratch", "!enter"]);
    expect(pick.calls).toEqual([`workspace create --focus --cwd ${fixturePaths.scratch}`]);
  });

  it("opens a named workspace from text typed into the real picker", () => {
    const fixturePaths = fixture();
    const pick = pickInPty(fixturePaths, ["+snoopy is big", "!enter"]);
    // The typed text is shown as the row enter will act on...
    expect(pick.output).toContain('new workspace "snoopy-is-big"');
    // ...and it lands in the active directory, named after the text.
    expect(pick.calls).toEqual([
      `workspace create --focus --cwd ${fixturePaths.root} --label snoopy-is-big`,
    ]);
  });

  it("names a workspace picked from the list when ctrl-n is pressed", () => {
    const fixturePaths = fixture();
    const pick = pickInPty(fixturePaths, ["+scratch", "!ctrl-n", "+snoopy", "!enter"]);
    expect(pick.output).toContain("Workspace name");
    expect(pick.calls).toEqual([
      `workspace create --focus --cwd ${fixturePaths.scratch} --label snoopy`,
    ]);
  });

  it("takes the name first and the directory second on ctrl-o", () => {
    const fixturePaths = fixture();
    const pick = pickInPty(fixturePaths, ["+snoopy", "!ctrl-o", "+scratch", "!enter"]);
    expect(pick.output).toContain("directory for snoopy");
    expect(pick.calls).toEqual([
      `workspace create --focus --cwd ${fixturePaths.scratch} --label snoopy`,
    ]);
  });

  it("asks for the name before the directory with --name-first", () => {
    const fixturePaths = fixture();
    const pick = pickInPty(fixturePaths, ["~snoopy", "+scratch", "!enter"], {
      extraArgs: ["--name-first"],
    });
    expect(pick.output).toContain("Workspace name");
    expect(pick.output).toContain("directory for snoopy");
    expect(pick.calls).toEqual([
      `workspace create --focus --cwd ${fixturePaths.scratch} --label snoopy`,
    ]);
  });

  it("creates nothing when the picker is cancelled", () => {
    const fixturePaths = fixture();
    const pick = pickInPty(fixturePaths, ["!esc"], { cwd: fixturePaths.free, caller: "w3" });
    expect(pick.calls).toEqual([]);
  });

  it("renders status glyphs, sorts by status ties, and updates recent.json on focus", () => {
    const tempDir = realpathSync(mkdtempSync(join(tmpdir(), "herdr-status-")));
    tempDirs.push(tempDir);
    const d1 = join(tempDir, "p1");
    const d2 = join(tempDir, "p2");
    const d3 = join(tempDir, "p3");
    mkdirSync(d1, { recursive: true });
    mkdirSync(d2, { recursive: true });
    mkdirSync(d3, { recursive: true });

    const snapshot = {
      result: {
        snapshot: {
          focused_pane_id: "w1:p1",
          focused_workspace_id: "w1",
          workspaces: [
            { workspace_id: "w1", label: "ws-caller", number: 1, focused: true },
            { workspace_id: "w2", label: "ws-working", number: 2 },
            { workspace_id: "w3", label: "ws-blocked", number: 3 },
            { workspace_id: "w4", label: "ws-done", number: 4 },
          ],
          panes: [
            { pane_id: "w1:p1", workspace_id: "w1", cwd: d1, agent_status: "idle" },
            { pane_id: "w2:p1", workspace_id: "w2", cwd: d2, agent_status: "working" },
            { pane_id: "w3:p1", workspace_id: "w3", cwd: d3, agent_status: "blocked" },
            { pane_id: "w4:p1", workspace_id: "w4", cwd: d3, agent_status: "done" },
          ],
        },
      },
    };

    const stub = (name: string, body: string) => {
      const path = join(tempDir, name);
      writeFileSync(path, body, "utf-8");
      chmodSync(path, 0o755);
      return path;
    };
    stub("herdr", `#!/bin/sh\nprintf '%s\\n' "$*" >> "${tempDir}/calls.log"\nprintf '{"result":{}}\\n'\n`);
    stub("zoxide", `#!/bin/sh\nprintf ''\n`);

    const socketPath = join(tempDir, "herdr.sock");
    const serverPath = join(tempDir, "server.py");
    writeFileSync(serverPath, FAKE_SERVER, "utf-8");
    const server = spawn("python3", [serverPath, socketPath, JSON.stringify(snapshot)], {
      stdio: ["ignore", "ignore", "ignore"],
    });
    servers.push(server);
    for (let waited = 0; !existsSync(socketPath) && waited < 100; waited += 1) {
      spawnSync("sleep", ["0.05"]);
    }

    const stateDir = join(tempDir, "state", "herdr-switch");
    mkdirSync(stateDir, { recursive: true });
    // Equal timestamps so status_rank breaks ties: working (w2) > blocked (w3) > done (w4)
    writeFileSync(
      join(stateDir, "recent.json"),
      JSON.stringify({ "space:w1": 100, "space:w2": 50, "space:w3": 50, "space:w4": 50 }),
      "utf-8",
    );

    const { output } = runScript(tempDir, ["--list"], { cwd: d1, caller: "w1" });
    const rows = rowsOf(output);

    const callerRow = rows.find((r) => r.target === "w1");
    expect(callerRow?.name).toBe("↪ ○ idle ws-caller");
    expect(callerRow?.detail).toBe("current");

    const workingRow = rows.find((r) => r.target === "w2");
    expect(workingRow?.name).toBe("↪ ● working ws-working");

    const blockedRow = rows.find((r) => r.target === "w3");
    expect(blockedRow?.name).toBe("↪ ! blocked ws-blocked");

    const doneRow = rows.find((r) => r.target === "w4");
    expect(doneRow?.name).toBe("↪ ✓ done ws-done");

    // Order: w2 (working) before w3 (blocked) before w4 (done)
    const w2Idx = rows.findIndex((r) => r.target === "w2");
    const w3Idx = rows.findIndex((r) => r.target === "w3");
    const w4Idx = rows.findIndex((r) => r.target === "w4");
    expect(w2Idx).toBeLessThan(w3Idx);
    expect(w3Idx).toBeLessThan(w4Idx);

    // Focusing updates recent.json
    runScript(tempDir, ["--select", "space:w3"], { cwd: d1, caller: "w1" });
    const recent = JSON.parse(readFileSync(join(stateDir, "recent.json"), "utf-8"));
    expect(recent["space:w3"]).toBeGreaterThan(50);
  });
});

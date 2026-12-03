"use strict";
// Runs the real npm/cli.js and uninstall.sh, as separate processes, against a
// scratch home and a scratch Applications folder: node --test Tests/installer/installer.test.js
//
// Both scripts run from a copy in which "/Applications" is rewritten to the
// scratch folder. PATH holds only stubs and the few real tools listed below, so
// nothing can reach this Mac's apps, processes, login items or shell profile.
//
// INSTALLER_CLI=<file> and INSTALLER_UNINSTALL=<file> test another version of the scripts.
// INSTALLER_DMG=<file> also installs a real DMG (into the same scratch folders).
const assert = require("node:assert/strict");
const { spawn, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

const root = path.resolve(__dirname, "../..");
const cliSource = process.env.INSTALLER_CLI || path.join(root, "npm", "cli.js");
const oldCli = process.env.INSTALLER_V050_CLI;
const oldDmg = process.env.INSTALLER_V050_DMG;
const uninstallSource = process.env.INSTALLER_UNINSTALL || path.join(root, "uninstall.sh");
const bundleId = "com.nicolaswebdev.docklayout";

const realTools = {
  "/usr/bin": ["plutil", "codesign", "readlink", "head", "id", "mktemp", "grep", "stat"],
  "/bin": ["rm", "rmdir", "mkdir", "mv"],
};

function write(file, text, mode) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
  if (mode) fs.chmodSync(file, mode);
}

function exec(command, args) {
  const result = spawnSync(command, args, { encoding: "utf8" });
  assert.equal(result.status, 0, `${command}: ${result.stderr}`);
  return result.stdout;
}

function exists(file) {
  return Boolean(fs.lstatSync(file, { throwIfNoEntry: false }));
}

function makeApp(app, version, id = bundleId) {
  write(
    path.join(app, "Contents", "Info.plist"),
    `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>${id}</string>
    <key>CFBundleExecutable</key><string>DockLayout</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${version}</string></dict></plist>`
  );
  write(path.join(app, "Contents", "MacOS", "DockLayout"), "#!/bin/sh\n", 0o755);
  write(path.join(app, "Contents", "Helpers", "docklayout"), `#!/bin/sh\necho ${version}\n`, 0o755);
  write(path.join(app, "Contents", "Resources", "completions", "_docklayout"), `#compdef docklayout\n# ${version}\n`);
  exec("/usr/bin/codesign", ["--force", "--sign", "-", path.join(app, "Contents", "Helpers", "docklayout")]);
  exec("/usr/bin/codesign", ["--force", "--sign", "-", app]);
}

function fixture(t) {
  const base = fs.mkdtempSync(path.join(fs.realpathSync(os.tmpdir()), "docklayout-test-"));
  t.after(() => fs.rmSync(base, { recursive: true, force: true }));
  const at = (...parts) => path.join(base, ...parts);
  const f = {
    home: at("home"),
    applications: at("Applications"),
    app: at("Applications", "Dock Layout.app"),
    rubberDock: at("Applications", "RubberDock.app"),
    link: at("home", ".local", "bin", "docklayout"),
    completion: at("home", ".config", "docklayout", "zsh", "_docklayout"),
    layout: at("home", ".config", "docklayout", "layouts", "Work.plist"),
    backup: at("home", ".config", "docklayout", "backups", "20261202-100000.plist"),
    sync: at("home", ".config", "docklayout", "sync.json"),
    zshrc: at("home", ".zshrc"),
    payload: at("payload", "Dock Layout.app"),
    log: at("log"),
  };
  for (const dir of [f.home, f.applications, at("tmp"), at("bin")]) fs.mkdirSync(dir, { recursive: true });
  write(f.layout, "my layout");
  write(f.backup, "my backup");
  write(f.sync, "{ \"repository\": \"fixture-only\", \"base\": \"unchanged\" }\n");
  write(f.zshrc, "# my shell\n");
  write(f.log, "");

  for (const [dir, tools] of Object.entries(realTools)) {
    for (const tool of tools) fs.symlinkSync(path.join(dir, tool), at("bin", tool));
  }
  const stub = (name, body) => write(at("bin", name), `#!/bin/sh\necho "${name} $*" >> "$FIXTURE_LOG"\n${body}\n`, 0o755);
  for (const name of ["open", "launchctl"]) stub(name, "");
  for (const name of ["pkill", "killall", "kill"]) stub(name, "");
  stub("osascript", 'echo "${FIXTURE_RUNNING:-none}"');
  stub("ditto", 'if [ -n "$FIXTURE_DITTO_FAILS" ]; then /bin/mkdir -p "$2/Contents"; exit 1; fi\nexec /usr/bin/ditto "$@"');
  // The stand-in DMG is a file holding the path of the folder to "mount".
  stub("hdiutil", `case "$1" in
    attach) src="$(/bin/cat "$2")"; while [ "$1" != -mountpoint ]; do shift; done; /usr/bin/ditto "$src" "$2" ;;
    detach) /bin/rm -rf "$2"/* ;;
  esac`);

  const scratchCopy = (source, name) => {
    const text = fs.readFileSync(source, "utf8");
    // Only whole paths: "${HOME}/Applications" must stay.
    const rewritten = text.replaceAll('"/Applications', `"${f.applications}`);
    assert.notEqual(rewritten, text);
    write(at(name), rewritten);
    return at(name);
  };
  const env = (extra) => ({
    HOME: f.home,
    PATH: at("bin"),
    TMPDIR: at("tmp"),
    FIXTURE_LOG: f.log,
    FIXTURE_DMG: at("dmg"),
    ...extra,
  });
  const cliArgs = (args, source = cliSource) =>
    ["--require", path.join(__dirname, "preload.js"), scratchCopy(source, source === cliSource ? "cli.js" : "v050.js"), ...args];
  f.cli = (args = [], extra = {}, source) =>
    spawnSync(process.execPath, cliArgs(args, source), { encoding: "utf8", env: env(extra) });
  /** Starts an upgrade and returns once the old app is moved aside and the new one isn't in place yet. */
  f.installPaused = async (version, mode = "pause", options = {}) => {
    const paused = at("paused");
    const resume = at("resume");
    const child = spawn(process.execPath, cliArgs([]), {
      stdio: "ignore",
      env: env({ ...f.release(version, options), FIXTURE_RENAME: mode, FIXTURE_PAUSED: paused, FIXTURE_RESUME: resume }),
    });
    const exit = new Promise((resolve) => child.on("exit", resolve));
    for (let i = 0; i < 1000 && !exists(paused); i++) await new Promise((next) => setTimeout(next, 20));
    assert.ok(exists(paused), "the install didn't reach the swap");
    assert.equal(exists(f.app), false);
    return () => {
      write(resume, "");
      return exit;
    };
  };
  f.release = (version, options = {}) => {
    fs.rmSync(path.dirname(f.payload), { recursive: true, force: true });
    const payload = options.renamed ? path.join(path.dirname(f.payload), "RubberDock.app") : f.payload;
    makeApp(payload, options.contains || version, options.id);
    if (options.damage) fs.appendFileSync(path.join(payload, "Contents", "Resources", "completions", "_docklayout"), "x");
    write(at("dmg"), path.dirname(f.payload));
    return { FIXTURE_TAG: `v${version}` };
  };
  f.install = (version, extra = {}, options = {}) => f.cli([], { ...f.release(version, options), ...extra });
  f.uninstallers = {
    "npx uninstall": (extra) => f.cli(["uninstall"], extra),
    "uninstall.sh": (extra) =>
      spawnSync("/bin/zsh", ["-f", scratchCopy(uninstallSource, "uninstall.sh")], { encoding: "utf8", env: env(extra) }),
  };
  f.version = (app = f.app) => exec(path.join(app, "Contents", "Helpers", "docklayout"), ["--version"]).trim();
  f.calls = (name) => fs.readFileSync(f.log, "utf8").split("\n").filter((line) => line.startsWith(`${name} `));
  f.at = at;
  return f;
}

/** True whatever happened: the user's own files are as they were, and no temporary files are left. */
function assertUntouched(f, interruptedDownload = false) {
  assert.equal(fs.readFileSync(f.layout, "utf8"), "my layout");
  assert.equal(fs.readFileSync(f.backup, "utf8"), "my backup");
  assert.equal(fs.readFileSync(f.sync, "utf8"), "{ \"repository\": \"fixture-only\", \"base\": \"unchanged\" }\n");
  assert.equal(fs.readFileSync(f.zshrc, "utf8"), "# my shell\n", "the shell profile was edited");
  for (const name of ["pkill", "killall", "kill"]) assert.deepEqual(f.calls(name), [], "a process was killed by name");
  assert.deepEqual(fs.readdirSync(f.applications).filter((name) => name.startsWith(".")), []);
  const temporaryFiles = fs.readdirSync(f.at("tmp"));
  if (interruptedDownload) {
    assert.equal(temporaryFiles.length, 1);
    assert.match(temporaryFiles[0], /^docklayout-/);
  } else {
    assert.deepEqual(temporaryFiles, []);
  }
}

function assertOldAppKept(f, result) {
  assert.notEqual(result.status, 0);
  assert.ok(exists(f.app), "the installed app is gone");
  assert.equal(f.version(), "0.3.0");
  exec("/usr/bin/codesign", ["--verify", "--deep", "--strict", f.app]);
  assertUntouched(f);
}

test("fresh install", (t) => {
  const f = fixture(t);
  const result = f.install("0.3.0");
  assert.equal(result.status, 0, result.stderr);
  assert.equal(f.version(), "0.3.0");
  assert.equal(fs.readlinkSync(f.link), path.join(f.app, "Contents", "Helpers", "docklayout"));
  assert.ok(exists(f.completion));
  assert.match(result.stdout, /fpath=\(~\/\.config\/docklayout\/zsh \$fpath\)/);
  assert.deepEqual(f.calls("open"), [`open ${f.app}`]);
  assertUntouched(f);
});

test("a fresh install doesn't create a shell profile", (t) => {
  const f = fixture(t);
  fs.rmSync(f.zshrc);
  assert.equal(f.install("0.3.0").status, 0);
  assert.equal(exists(f.zshrc), false);
});

test("upgrade replaces the app, quits only that copy, and can be repeated", (t) => {
  const f = fixture(t);
  f.install("0.3.0");
  for (const version of ["0.4.0", "0.4.0"]) {
    write(f.log, "");
    const result = f.install(version, { FIXTURE_RUNNING: "quit" });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(f.version(), version);
    assert.match(fs.readFileSync(f.completion, "utf8"), /0\.4\.0/);
    assert.ok(f.calls("osascript")[0], "the running app wasn't asked to quit");
    assertUntouched(f);
  }
  assert.ok(fs.readFileSync(f.log, "utf8").includes(`${bundleId} ${f.app}`));
});

test("an app in ~/Applications is upgraded there", (t) => {
  const f = fixture(t);
  const app = path.join(f.home, "Applications", "Dock Layout.app");
  makeApp(app, "0.3.0");
  assert.equal(f.install("0.4.0").status, 0);
  assert.equal(exec(path.join(app, "Contents", "Helpers", "docklayout"), []).trim(), "0.4.0");
  assert.equal(exists(f.app), false);
});

test("a failed copy keeps the old app", (t) => {
  const f = fixture(t);
  f.install("0.3.0");
  write(f.log, "");
  assertOldAppKept(f, f.install("0.4.0", { FIXTURE_DITTO_FAILS: "1" }));
  assert.deepEqual(f.calls("osascript"), [], "the app was quit before the new one was ready");
  assert.equal(f.install("0.4.0").status, 0);
  assert.equal(f.version(), "0.4.0");
});

test("a failed swap puts the old app back and reopens it", (t) => {
  const f = fixture(t);
  f.install("0.3.0");
  write(f.log, "");
  assertOldAppKept(f, f.install("0.4.0", { FIXTURE_RENAME: "fail", FIXTURE_RUNNING: "quit" }));
  assert.deepEqual(f.calls("open"), [`open ${f.app}`]);
});

test("an install killed mid-swap is recovered by the next one", (t) => {
  const f = fixture(t);
  f.install("0.3.0");
  f.install("0.4.0", { FIXTURE_RENAME: "kill" });
  assert.equal(exists(f.app), false, "the fixture didn't stop between the two renames");
  // Even if the retry fails, the old app is back and nothing else is left.
  assert.notEqual(f.install("0.4.0", { FIXTURE_DITTO_FAILS: "1" }).status, 0);
  assert.equal(f.version(), "0.3.0");
  assert.deepEqual(fs.readdirSync(f.applications), ["Dock Layout.app"]);
  assert.equal(f.install("0.4.0").status, 0);
  assert.equal(f.version(), "0.4.0");
});

test("an app that won't quit is not replaced", (t) => {
  const f = fixture(t);
  f.install("0.3.0");
  assertOldAppKept(f, f.install("0.4.0", { FIXTURE_RUNNING: "running" }));
});

for (const [what, options, extra] of [
  ["damaged", { damage: true }],
  ["the wrong version", { contains: "0.3.9" }],
  ["another app", { id: "com.example.other" }],
  ["not the file GitHub lists", {}, { FIXTURE_DIGEST: "sha256:0" }],
]) {
  test(`a download that is ${what} keeps the old app`, (t) => {
    const f = fixture(t);
    f.install("0.3.0");
    assertOldAppKept(f, f.install("0.4.0", extra, options));
  });
}

test("install leaves a foreign app, command and completion alone", (t) => {
  const f = fixture(t);
  fs.mkdirSync(path.dirname(f.link), { recursive: true });
  fs.symlinkSync(f.at("homebrew", "docklayout"), f.link);
  write(f.completion, "# mine\n");
  assert.equal(f.install("0.3.0").status, 0);
  assert.equal(fs.readlinkSync(f.link), f.at("homebrew", "docklayout"));
  assert.equal(fs.readFileSync(f.completion, "utf8"), "# mine\n");

  fs.unlinkSync(f.link);
  write(f.link, "my script");
  assert.equal(f.install("0.4.0").status, 0);
  assert.equal(fs.readFileSync(f.link, "utf8"), "my script");

  fs.rmSync(f.app, { recursive: true });
  makeApp(f.app, "9.9.9", "com.example.other");
  assert.notEqual(f.install("0.4.0").status, 0);
  assert.equal(f.version(), "9.9.9");
  assertUntouched(f);
});

test("install takes over the 0.2 command link", (t) => {
  const f = fixture(t);
  fs.mkdirSync(path.dirname(f.link), { recursive: true });
  fs.symlinkSync(path.join(f.home, "Library", "Application Support", "docklayout", "docklayout"), f.link);
  assert.equal(f.install("0.3.0").status, 0);
  assert.equal(fs.readlinkSync(f.link), path.join(f.app, "Contents", "Helpers", "docklayout"));
});

for (const name of ["npx uninstall", "uninstall.sh"]) {
  test(`${name} removes what was installed and keeps layouts`, (t) => {
    const f = fixture(t);
    const support = path.join(f.home, "Library", "Application Support", "docklayout");
    f.install("0.3.0");
    write(path.join(support, "docklayout"), '#!/usr/bin/env python3\n"""Save and load macOS Dock layouts.\n');
    makeApp(path.join(support, "DockLayout.app"), "0.2.0");
    write(path.join(f.home, "Library", "LaunchAgents", `${bundleId}.plist`), "");
    const result = f.uninstallers[name]();
    assert.equal(result.status, 0, result.stderr);
    for (const gone of [f.app, f.link, path.dirname(f.completion), support]) {
      assert.equal(exists(gone), false, `${gone} is still there`);
    }
    assert.deepEqual(fs.readdirSync(path.join(f.home, "Library", "LaunchAgents")), []);
    assertUntouched(f);
    assert.equal(f.uninstallers[name]().status, 0, "a second run fails");
  });

  test(`${name} leaves files it doesn't own`, (t) => {
    const f = fixture(t);
    const notes = path.join(f.home, "Library", "Application Support", "docklayout", "notes.txt");
    makeApp(f.app, "9.9.9", "com.example.other");
    fs.mkdirSync(path.dirname(f.link), { recursive: true });
    fs.symlinkSync(f.at("homebrew", "docklayout"), f.link);
    write(f.completion, "# mine\n");
    write(notes, "mine");
    const result = f.uninstallers[name]();
    assert.equal(result.status, 0, result.stderr);
    assert.ok(exists(f.app), "another app was deleted");
    assert.ok(exists(f.link), "another command's link was deleted");
    assert.ok(exists(f.completion), "another completion was deleted");
    assert.ok(exists(notes), "an unrelated file was deleted");
    assertUntouched(f);
  });
}

/** Files in places our own temporary files could be mistaken for. None of them is ours. */
function plantForeignFiles(f) {
  const outside = f.at("outside", "user-file.txt");
  const files = [
    path.join(f.applications, ".Dock Layout.previous", "user-file.txt"),
    path.join(f.applications, ".docklayout-install-99999999-x", "user-file.txt"),
    path.join(f.applications, ".docklayout-install-mine", "previous.app", "user-file.txt"),
    path.join(f.applications, ".docklayout-install-mine", "new.app", "user-file.txt"),
    path.join(f.home, "Applications", ".Dock Layout.previous", "user-file.txt"),
    path.join(f.home, "Library", "Application Support", "docklayout", "DockLayout.app", "user-file.txt"),
    path.join(f.home, "Library", "Application Support", "docklayout", "docklayout"),
    outside,
  ];
  for (const file of files) write(file, "mine");
  // A copy of the app someone parked under our old rollback name is still theirs.
  makeApp(path.join(f.applications, ".Dock Layout.previous", "Contents", "kept.app"), "0.1.0");
  fs.symlinkSync(path.dirname(outside), path.join(f.applications, ".docklayout-install-link"));
  return () => {
    for (const file of files) assert.ok(exists(file), `${path.relative(f.at(), file)} was deleted`);
    assert.ok(exists(path.join(f.applications, ".docklayout-install-link")));
  };
}

const actions = {
  install: (f, extra) => f.install("0.4.0", extra),
  "npx uninstall": (f, extra) => f.uninstallers["npx uninstall"](extra),
  "uninstall.sh": (f, extra) => f.uninstallers["uninstall.sh"](extra),
};

for (const [name, act] of Object.entries(actions)) {
  for (const installed of [false, true]) {
    test(`${name} leaves foreign files at temporary names, ${installed ? "with" : "without"} an app installed`, (t) => {
      const f = fixture(t);
      if (installed) makeApp(f.app, "0.3.0");
      const assertKept = plantForeignFiles(f);
      for (let round = 0; round < 2; round++) {
        const result = act(f);
        assert.equal(result.status, 0, result.stderr);
        assertKept();
      }
      assert.equal(exists(f.app), name === "install");
    });
  }

  test(`${name} keeps a file added to an interrupted install's folder`, (t) => {
    const f = fixture(t);
    f.install("0.3.0");
    f.install("0.4.0", { FIXTURE_RENAME: "kill" });
    const work = fs.readdirSync(f.applications).find((entry) => entry.startsWith(".rubberdock-install-"));
    const mine = path.join(f.applications, work, "user-file.txt");
    write(mine, "mine");
    assert.equal(act(f).status, 0);
    assert.ok(exists(mine), "the file was deleted");
    assert.equal(exists(f.app), name === "install");
    assert.deepEqual(fs.readdirSync(path.dirname(mine)).filter((entry) => entry.endsWith(".app")), []);
  });

  test(`${name} during another install's swap can't touch its rollback copy`, async (t) => {
    const f = fixture(t);
    f.install("0.3.0");
    const finish = await f.installPaused("0.4.0", "pause-fail");
    const result = act(f);
    assert.notEqual(await finish(), 0);
    assert.ok(exists(f.app), "the old app couldn't be put back");
    assert.equal(f.version(), "0.3.0");
    assert.notEqual(result.status, 0, "it ran at the same time");
    assert.match(result.stderr, /already running/);
    assert.ok(exists(f.link));
    // The lock goes away with the process that held it.
    assert.equal(act(f).status, 0);
  });

  test(`${name} recovers after an uninstall killed while deleting`, (t) => {
    const f = fixture(t);
    f.install("0.3.0");
    f.uninstallers["npx uninstall"]({ FIXTURE_RM_KILLS: f.applications });
    const result = act(f);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(fs.readdirSync(f.applications), name === "install" ? ["Dock Layout.app"] : []);
  });
}

for (const name of ["npx uninstall", "uninstall.sh"]) {
  test(`install can't start during ${name}`, (t) => {
    const f = fixture(t);
    f.install("0.3.0");
    const release = f.release("0.4.0");
    // The uninstaller is waiting for the app to quit when the install starts.
    write(
      f.at("bin", "osascript"),
      `#!/bin/sh\nif [ ! -e "${f.at("inner")}" ]; then : > "${f.at("inner")}"
      "${process.execPath}" --require "${path.join(__dirname, "preload.js")}" "${f.at("cli.js")}" > "${f.at("inner")}" 2>&1
      fi\necho quit\n`,
      0o755
    );
    const result = f.uninstallers[name](release);
    assert.equal(result.status, 0, result.stderr);
    assert.match(fs.readFileSync(f.at("inner"), "utf8"), /already running/);
    assert.deepEqual(fs.readdirSync(f.applications), []);
  });
}

test("an app that takes the destination mid-swap is kept, and so is the old app", async (t) => {
  const f = fixture(t);
  f.install("0.3.0");
  const finish = await f.installPaused("0.4.0");
  makeApp(f.app, "9.9.9", "com.example.other");
  assert.notEqual(await finish(), 0);
  assert.equal(f.version(), "9.9.9");
  for (const act of Object.values(actions)) {
    act(f);
    assert.equal(f.version(), "9.9.9");
  }
  fs.rmSync(f.app, { recursive: true });
  assert.notEqual(f.install("0.4.0", { FIXTURE_DITTO_FAILS: "1" }).status, 0);
  assert.ok(exists(f.app), "the old app is gone");
  assert.equal(f.version(), "0.3.0");
});

test("an app swapped for another one while the old one quits is kept", (t) => {
  const f = fixture(t);
  for (const name of Object.keys(actions)) {
    fs.rmSync(f.app, { recursive: true, force: true });
    makeApp(f.app, "0.3.0");
    makeApp(f.at("other.app"), "9.9.9", "com.example.other");
    // The stub for the quit script does the swapping.
    write(
      f.at("bin", "osascript"),
      `#!/bin/sh\nif [ -d "${f.at("other.app")}" ]; then /bin/rm -rf "${f.app}"; /bin/mv "${f.at("other.app")}" "${f.app}"; fi\necho quit\n`,
      0o755
    );
    assert.notEqual(actions[name](f).status, 0, name);
    assert.ok(exists(f.app), `${name} deleted the other app`);
    assert.equal(f.version(), "9.9.9", name);
  }
});

function fixtureDmg(file) {
  const version = path.basename(file).match(/(\d+\.\d+\.\d+)/)[1];
  return { version, env: { FIXTURE_TAG: `v${version}`, FIXTURE_DMG: file } };
}

function mountRealDMGs(f) {
  fs.rmSync(f.at("bin", "hdiutil"));
  fs.symlinkSync("/usr/bin/hdiutil", f.at("bin", "hdiutil"));
}

function seedRelease(f) {
  assert.equal(f.install("0.5.0").status, 0);
  write(path.join(f.applications, "notes.txt"), "keep these notes");
  return fs.readFileSync(path.join(f.app, "Contents", "Info.plist"));
}

function assertRenamed(f, version, app = f.rubberDock) {
  assert.equal(exists(f.app), false);
  assert.equal(f.version(app), version);
  assert.equal(fs.readlinkSync(f.link), path.join(app, "Contents", "Helpers", "docklayout"));
  assert.equal(f.cli(["--version"]).stdout.trim(), version);
  assertUntouched(f);
}

test("0.5.0 migrates to RubberDock with the same data and no old bundle", (t) => {
  const f = fixture(t);
  seedRelease(f);
  const result = f.install("0.5.1", { FIXTURE_RUNNING: "quit" }, { renamed: true });
  assert.equal(result.status, 0, result.stderr);
  assertRenamed(f, "0.5.1");
  assert.equal(fs.readFileSync(path.join(f.applications, "notes.txt"), "utf8"), "keep these notes");
  assert.ok(fs.readFileSync(f.log, "utf8").includes(`${bundleId} ${f.app}\n`));
  assert.equal(f.calls("open").at(-1), `open ${f.rubberDock}`);
  assert.equal(f.install("0.5.2", {}, { renamed: true }).status, 0);
  assertRenamed(f, "0.5.2");
});

test("migration stays in the previous user Applications folder", (t) => {
  const f = fixture(t);
  const dir = path.join(f.home, "Applications");
  makeApp(path.join(dir, "Dock Layout.app"), "0.5.0");
  const result = f.install("0.5.1", {}, { renamed: true });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(exists(path.join(dir, "Dock Layout.app")), false);
  assertRenamed(f, "0.5.1", path.join(dir, "RubberDock.app"));
});

for (const mode of ["fail", "kill"]) {
  test(`a ${mode} during the renamed swap restores the original path and link`, (t) => {
    const f = fixture(t);
    const original = seedRelease(f);
    const link = fs.readlinkSync(f.link);
    write(f.log, "");
    assert.notEqual(f.install("0.5.1", { FIXTURE_RENAME: mode, FIXTURE_RUNNING: "quit" }, { renamed: true }).status, 0);
    if (mode === "kill") {
      assert.equal(exists(f.app), false);
      assert.notEqual(f.install("0.5.1", { FIXTURE_DITTO_FAILS: "1" }, { renamed: true }).status, 0);
    } else {
      assert.deepEqual(f.calls("open"), [`open ${f.app}`]);
    }
    assert.equal(exists(f.rubberDock), false);
    assert.equal(f.version(), "0.5.0");
    assert.deepEqual(fs.readFileSync(path.join(f.app, "Contents", "Info.plist")), original);
    assert.equal(fs.readlinkSync(f.link), link);
    assert.equal(fs.readFileSync(path.join(f.applications, "notes.txt"), "utf8"), "keep these notes");
    assertUntouched(f, mode === "kill");
  });
}

for (const id of [bundleId, "com.example.other"]) {
  test(`all install and uninstall entry points leave both occupied paths alone (${id})`, (t) => {
    const f = fixture(t);
    seedRelease(f);
    makeApp(f.rubberDock, "0.5.1", id);
    for (const act of [() => f.install("0.5.2", {}, { renamed: true }), ...Object.values(f.uninstallers)]) {
      const result = act();
      assert.notEqual(result.status, 0);
      assert.match(result.stderr, /Multiple install paths/);
      assert.equal(f.version(), "0.5.0");
      assert.equal(f.version(f.rubberDock), "0.5.1");
      assert.equal(fs.readlinkSync(f.link), path.join(f.app, "Contents", "Helpers", "docklayout"));
      assert.deepEqual(f.calls("osascript"), []);
      assertUntouched(f);
    }
  });
}

test("a same-ID install owned by another user is not replaced or removed", (t) => {
  const f = fixture(t);
  seedRelease(f);
  const foreign = { FIXTURE_FOREIGN_OWNER: f.app };
  assert.notEqual(f.install("0.5.1", foreign, { renamed: true }).status, 0);
  assert.equal(f.uninstallers["npx uninstall"](foreign).status, 0);
  assert.equal(f.version(), "0.5.0");
  assert.equal(fs.readlinkSync(f.link), path.join(f.app, "Contents", "Helpers", "docklayout"));
  assert.deepEqual(f.calls("osascript"), []);
  assertUntouched(f);
});

for (const name of ["npx uninstall", "uninstall.sh"]) {
  test(`${name} removes RubberDock and leaves saved bytes and foreign helper links alone`, (t) => {
    const f = fixture(t);
    const unrelated = f.at("other", "RubberDock.app", "Contents", "Helpers", "docklayout");
    fs.mkdirSync(path.dirname(f.link), { recursive: true });
    fs.symlinkSync(unrelated, f.link);
    assert.equal(f.install("0.5.1", {}, { renamed: true }).status, 0);
    assert.equal(fs.readlinkSync(f.link), unrelated);
    assert.equal(f.uninstallers[name]().status, 0);
    assert.equal(exists(f.rubberDock), false);
    assert.equal(fs.readlinkSync(f.link), unrelated);
    assertUntouched(f);
  });
}

test("a real RubberDock DMG installs into scratch", { skip: !process.env.INSTALLER_DMG }, (t) => {
  const f = fixture(t);
  mountRealDMGs(f);
  const { version, env } = fixtureDmg(process.env.INSTALLER_DMG);
  for (const round of ["fresh", "upgrade"]) {
    const result = f.cli([], env);
    assert.equal(result.status, 0, `${round}: ${result.stderr}`);
    assertRenamed(f, version);
    exec("/usr/bin/codesign", ["--verify", "--deep", "--strict", f.rubberDock]);
  }
});

test("the published DMG migrates to the real RubberDock DMG and the pinned npm limits reproduce",
     { skip: !oldDmg || !oldCli || !process.env.INSTALLER_DMG }, (t) => {
  const f = fixture(t);
  mountRealDMGs(f);
  const old = fixtureDmg(oldDmg);
  const next = fixtureDmg(process.env.INSTALLER_DMG);
  assert.equal(f.cli([], old.env).status, 0, "current installer still handles the published DMG");
  const pinnedBefore = f.cli(["--version"], old.env, oldCli);
  assert.equal(pinnedBefore.stdout.trim(), "0.5.0");
  const pinnedInstall = f.cli([], { ...next.env, FIXTURE_TAG: "v0.5.1" }, oldCli);
  assert.notEqual(pinnedInstall.status, 0);
  assert.match(pinnedInstall.stderr, /ditto copy failed|ditto .*failed/);
  assert.equal(f.version(), "0.5.0");
  assert.deepEqual(f.calls("osascript"), []);
  const result = f.cli([], next.env);
  assert.equal(result.status, 0, result.stderr);
  assertRenamed(f, next.version);
  assert.notEqual(f.cli(["--version"], next.env, oldCli).status, 0);
  assert.equal(f.cli(["uninstall"], next.env, oldCli).status, 0);
  assert.equal(f.version(f.rubberDock), next.version);
  assertUntouched(f);
});

test("the pinned npm installer rejects a renamed payload before it quits v0.5.0", { skip: !oldCli }, (t) => {
  const f = fixture(t);
  seedRelease(f);
  const result = f.cli([], f.release("0.5.1", { renamed: true }), oldCli);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /ditto .*failed/);
  assert.equal(f.version(), "0.5.0");
  assert.equal(exists(f.rubberDock), false);
  assert.deepEqual(f.calls("osascript"), []);
  assertUntouched(f);
});

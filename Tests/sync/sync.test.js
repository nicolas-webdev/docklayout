// Runs the built docklayout command against a stand-in for GitHub (gh.js).
// `scripts/check-sync.sh` builds the command and runs this.
//
// Every Mac here is a scratch folder, every layout is made up, and the only
// `gh` on the PATH is the stand-in, so no sign-in or network is ever used.
"use strict";

const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const cli = process.env.DOCKLAYOUT_CLI;
assert.ok(cli && path.isAbsolute(cli), "run this through scripts/check-sync.sh");
const snapshotPath = "docklayout-layouts.json";

/** A layout file. `flip` writes the same layout with its keys in another order. */
function plist(label, { flip = false, extra = "", tile = "" } = {}) {
  const parts = [
    `<key>file-label</key><string>${label}</string>`,
    `<key>book</key><data>${Buffer.from(`bookmark ${label}`).toString("base64")}</data>`,
    "<key>dock-extra</key><false/><key>parent-mod-date</key><integer>3847562019</integer>",
  ];
  if (flip) parts.reverse();
  return `<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>persistent-apps</key><array><dict><key>tile-data</key><dict>${parts.join("")}</dict>${tile}
<key>tile-type</key><string>file-tile</string></dict></array><key>persistent-others</key><array/>${extra}</dict></plist>\n`;
}

function binary(text) {
  return execFileSync("/usr/bin/plutil", ["-convert", "binary1", "-o", "-", "-"], { input: text });
}

function snapshot(layouts, changes = {}) {
  const entries = Object.entries(layouts).map(([name, data]) => ({ name, plist: Buffer.from(data).toString("base64") }));
  return JSON.stringify({ format: "docklayout-layouts", version: 1, layouts: entries, ...changes });
}

class World {
  constructor(t) {
    this.root = fs.mkdtempSync(path.join(os.tmpdir(), "docklayout-sync-"));
    t.after(() => fs.rmSync(this.root, { recursive: true, force: true }));
    const bin = path.join(this.root, "bin");
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, "gh"), `#!/bin/sh\nexec '${process.execPath}' '${path.join(__dirname, "gh.js")}' "$@"\n`, { mode: 0o755 });
    this.env = {
      PATH: `${bin}:/usr/bin:/bin`, FAKE_GITHUB: this.root, TMPDIR: os.tmpdir(),
      GH_HOST: "example.com", GH_REPO: "someone/else", GH_DEBUG: "api", CLICOLOR_FORCE: "1",
    };
    this.github = {
      repos: { 41: { full_name: "me/docks", private: true, visibility: "private", fork: false, files: {} } },
      redirects: {}, steps: [], history: [],
    };
  }

  get github() { return JSON.parse(fs.readFileSync(path.join(this.root, "github.json"), "utf8")); }
  set github(value) { fs.writeFileSync(path.join(this.root, "github.json"), JSON.stringify(value)); }
  change(body) { const github = this.github; body(github.repos[41], github); this.github = github; }
  step(...steps) { this.change((_, github) => github.steps.push(...steps)); }
  stepResult() { return JSON.parse(fs.readFileSync(path.join(this.root, "step.json"), "utf8")); }

  get requests() {
    const file = path.join(this.root, "requests.jsonl");
    return fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim().split("\n").map((line) => JSON.parse(line)) : [];
  }
  get uploads() { return this.requests.filter((request) => request.method !== "GET").length; }

  setRemote(text, mode = "100644") {
    this.change((repo) => { repo.files[snapshotPath] = { mode, content: Buffer.from(text).toString("base64") }; });
  }
  remote() {
    const file = this.github.repos[41].files[snapshotPath];
    if (!file) return null;
    const { layouts } = JSON.parse(Buffer.from(file.content, "base64"));
    return Object.fromEntries(layouts.map((entry) => [entry.name, Buffer.from(entry.plist, "base64").toString("latin1")]));
  }

  mac(name, layouts = {}) {
    const mac = new Mac(this, name);
    for (const [layout, data] of Object.entries(layouts)) mac.write(layout, data);
    return mac;
  }
  /** Macs that share the repository and have synced these layouts. */
  synced(layouts, ...names) {
    const macs = names.map((name, index) => this.mac(name, index === 0 ? layouts : {}));
    for (const mac of macs) { mac.setUp(); mac.ok("sync"); }
    return macs;
  }
}

class Mac {
  constructor(world, name) {
    this.world = world;
    this.home = path.join(world.root, name);
    this.base = path.join(this.home, ".config/docklayout");
    this.folder = path.join(this.base, "layouts");
    fs.mkdirSync(this.folder, { recursive: true });
  }
  file(name) { return path.join(this.folder, `${name}.plist`); }
  write(name, data) { fs.writeFileSync(this.file(name), data); }
  read(name) { return fs.readFileSync(this.file(name)); }
  layouts() {
    return Object.fromEntries(fs.readdirSync(this.folder).sort().map((file) =>
      [file.replace(/\.plist$/, ""), fs.readFileSync(path.join(this.folder, file), "latin1")]));
  }
  run(args, { input = "", env = {} } = {}) {
    const result = spawnSync(cli, args, {
      input, encoding: "utf8", timeout: 60000,
      env: { ...this.world.env, HOME: this.home, DOCKLAYOUT_DIR: this.base, ...env },
    });
    return { status: result.status, output: result.stdout + result.stderr };
  }
  /** The same command, for a step that runs in the middle of another sync. */
  command(...args) {
    return `HOME='${this.home}' DOCKLAYOUT_DIR='${this.base}' '${cli}' ${args.join(" ")}`;
  }
  ok(...args) {
    const { status, output } = this.run(args);
    assert.equal(status, 0, output);
    return output;
  }
  fails(pattern, ...args) {
    const { status, output } = this.run(args);
    assert.equal(status, 1, output);
    assert.match(output, pattern);
    return output;
  }
  setUp(name = "me/docks") {
    const { status, output } = this.run(["sync", "setup", name], { input: "yes\n" });
    assert.equal(status, 0, output);
  }
  /** Runs a sync that must fail with nothing changed here, and nothing uploaded. */
  refuses(pattern, args = ["sync"]) {
    const [layouts, uploads] = [this.layouts(), this.world.uploads];
    const state = fs.readFileSync(path.join(this.base, "sync.json"), "utf8");
    const output = this.fails(pattern, ...args);
    assert.deepEqual(this.layouts(), layouts);
    assert.equal(fs.readFileSync(path.join(this.base, "sync.json"), "utf8"), state);
    assert.equal(this.world.uploads, uploads, "something was uploaded");
    return output;
  }
}

test("two Macs exchange layouts, byte for byte", (t) => {
  const world = new World(t);
  const work = binary(plist("Work"));
  const a = world.mac("a", { Work: work, Text: plist("Text") });
  a.setUp();
  assert.equal(world.uploads, 0, "setup uploads nothing");
  assert.match(a.ok("sync"), /Uploaded: Text, Work\n/);

  // A Mac where docklayout never ran has none of its folders.
  const b = world.mac("b");
  fs.rmSync(b.base, { recursive: true });
  b.setUp();
  assert.match(b.ok("sync"), /Downloaded: Text, Work\n/);
  assert.deepEqual(b.read("Work"), work);
  assert.deepEqual(b.layouts(), a.layouts());
  assert.match(b.ok("show", "Work"), /1\. Work/);

  b.write("Work", binary(plist("Work edited on b")));
  assert.match(b.ok("sync"), /^Uploaded: Work\n$/);
  assert.match(a.ok("sync"), /^Downloaded: Work\n$/);
  assert.deepEqual(a.read("Work"), b.read("Work"));

  a.write("OnlyA", plist("OnlyA"));
  b.write("OnlyB", plist("OnlyB"));
  a.ok("sync");
  assert.match(b.ok("sync"), /Uploaded: OnlyB\nDownloaded: OnlyA\n/);
  a.ok("sync");
  assert.deepEqual(a.layouts(), b.layouts());
  assert.deepEqual(world.remote(), a.layouts());
  assert.deepEqual(Object.keys(a.layouts()), ["OnlyA", "OnlyB", "Text", "Work"]);

  const uploads = world.uploads;
  assert.equal(a.ok("sync"), "Nothing to sync.\n");
  assert.equal(world.uploads, uploads);
});

test("uploads layouts and nothing else", (t) => {
  const world = new World(t);
  const a = world.mac("a", { Work: plist("Work") });
  fs.mkdirSync(path.join(a.base, "backups"));
  for (const file of ["backups/20260101-000000.plist", "settings.json", "layouts/.hidden.plist", "layouts/notes.txt"]) {
    fs.writeFileSync(path.join(a.base, file), plist("SECRET"));
  }
  a.setUp();
  a.ok("sync");
  const sent = world.requests.filter((request) => request.body).map((request) => JSON.parse(request.body));
  assert.equal(sent.length, 1);
  assert.deepEqual(Object.keys(sent[0]).sort(), ["content", "message"]);
  assert.equal(sent[0].message, "Update Dock layouts");
  assert.deepEqual(world.remote(), { Work: plist("Work") });
  // After the first lookup by name, requests name the repository by its id.
  assert.deepEqual(world.requests.filter(({ path }) => !path.startsWith("repositories/41")).map(({ path }) => path), ["repos/me/docks"]);
});

test("setup says what is uploaded, and asks before contacting GitHub", (t) => {
  const world = new World(t);
  const a = world.mac("a", { Work: plist("Work") });
  for (const input of ["", "no\n", "\n"]) {
    const { status, output } = a.run(["sync", "setup", "me/docks"], { input });
    assert.equal(status, 1);
    assert.match(output, /paths of apps and\n\s+folders[^]*bookmark data[^]*Git keeps every version/);
  }
  a.fails(/Sync isn't set up/, "sync");
  a.fails(/Sync isn't set up/, "sync", "off");
  assert.equal(world.requests.length, 0);

  a.setUp();
  a.ok("sync");
  world.change((_, github) => { github.repos[42] = { ...github.repos[41], full_name: "me/other", files: {} }; });
  const other = a.run(["sync", "setup", "me/other"], { input: "yes\n" });
  assert.match(other.output, /already uses me\/docks/);
  a.ok("sync", "off");
  const requests = world.requests.length;
  a.fails(/Sync isn't set up/, "sync");
  assert.equal(world.requests.length, requests);
  assert.deepEqual(Object.keys(a.layouts()), ["Work"]);
});

test("the same layout edited on both Macs stops the sync, and the advice keeps both", (t) => {
  const world = new World(t);
  const [a, b] = world.synced({ Work: plist("Work") }, "a", "b");
  a.write("Work", plist("from a"));
  b.write("Work", plist("from b"));
  b.write("New", plist("New"));
  a.ok("sync");
  const before = world.remote();
  const output = b.refuses(/Work differs here and on GitHub/);
  assert.deepEqual(world.remote(), before);

  const advice = output.match(/^ {2}docklayout .*$/gm).map((line) => line.trim().split(" ").slice(1));
  assert.deepEqual(advice, [["rename", "Work", "Work-copy"], ["sync", "get", "Work"]]);
  advice.forEach((args) => b.ok(...args));
  assert.equal(b.layouts().Work, plist("from a"));
  assert.equal(b.layouts()["Work-copy"], plist("from b"));
  a.ok("sync");
  assert.deepEqual(a.layouts(), b.layouts());
});

test("a first sync stops at a different layout with the same name", (t) => {
  const world = new World(t);
  world.synced({ Work: plist("from a"), Same: plist("Same") }, "a");
  const b = world.mac("b", { Work: plist("from b"), Same: binary(plist("Same", { flip: true })), New: plist("New") });
  b.setUp();
  const before = world.remote();
  const output = b.refuses(/Work differs/);
  assert.doesNotMatch(output, /Same/, "the same layout in another file format is no conflict");
  assert.deepEqual(world.remote(), before);
  b.ok("rename", "Work", "Mine");
  const same = b.read("Same");
  assert.match(b.ok("sync"), /Uploaded: Mine, New\nDownloaded: Work\n/);
  assert.deepEqual(b.read("Same"), same, "a file that already matches is not rewritten");
});

test("names that differ only in capitals stop the sync", (t) => {
  const world = new World(t);
  const [a, b] = world.synced({ Work: plist("Work") }, "a", "b");
  a.ok("rename", "Work", "work");
  assert.match(a.refuses(/differ only in capital letters/), /docklayout rename work Work/);
  a.ok("rename", "work", "Work");
  assert.equal(a.ok("sync"), "Nothing to sync.\n");
  b.ok("sync");
});

test("a layout saved again without a change is not an edit", (t) => {
  const world = new World(t);
  const [a, b] = world.synced({ Work: plist("Work") }, "a", "b");
  a.write("Work", binary(plist("Work", { flip: true })));
  b.write("Work", plist("Work edited"));
  b.ok("sync");
  assert.match(a.ok("sync"), /^Downloaded: Work\n$/);
});

test("deleting or renaming stays on this Mac, and is never undone by a sync", (t) => {
  const world = new World(t);
  const [a, b] = world.synced({ Work: plist("Work"), Play: plist("Play") }, "a", "b");
  a.ok("delete", "Play");
  a.ok("rename", "Work", "Office");
  assert.match(a.ok("sync"), /Uploaded: Office\nDeleted here, still on GitHub: Play, Work\n/);
  a.ok("sync");
  assert.match(b.ok("sync"), /^Downloaded: Office\n$/);
  b.write("Play", plist("Play edited on b"));
  b.ok("sync");
  a.ok("sync");
  assert.deepEqual(Object.keys(a.layouts()), ["Office"]);
  assert.deepEqual(Object.keys(b.layouts()), ["Office", "Play", "Work"]);

  a.refuses(/GitHub has no layout "Nope"/, ["sync", "get", "Nope"]);
  a.refuses(/already saved on this Mac/, ["sync", "get", "office"]);
  a.refuses(/Invalid layout name/, ["sync", "get", "../Play"]);
  assert.match(a.ok("sync", "get", "Play"), /Downloaded: Play\n/);
  assert.equal(a.layouts().Play, plist("Play edited on b"));
  // A new layout under a deleted name whose last version is known is an edit.
  a.write("Work", plist("Work again"));
  assert.match(a.ok("sync"), /Uploaded: Work\n/);
});

test("a layout removed from GitHub by hand is kept here, and not uploaded again", (t) => {
  const world = new World(t);
  const [a] = world.synced({ Work: plist("Work"), Play: plist("Play") }, "a");
  world.setRemote(snapshot({ Work: plist("Work") }));
  for (let round = 0; round < 2; round++) {
    assert.match(a.ok("sync"), /Removed from GitHub, kept here: Play/);
  }
  assert.deepEqual(Object.keys(a.layouts()), ["Play", "Work"]);
  assert.deepEqual(Object.keys(world.remote()), ["Work"]);

  world.change((repo) => { repo.files = {}; });
  a.refuses(/no longer on GitHub/);
});

test("an upload that loses a race overwrites nothing, and the next sync merges", (t) => {
  for (const first of [true, false]) {
    const world = new World(t);
    const [a, b] = [world.mac("a"), world.mac("b")];
    a.setUp();
    b.setUp();
    if (!first) { a.write("Base", plist("Base")); a.ok("sync"); b.ok("sync"); }
    a.write("OnlyA", plist("OnlyA"));
    b.write("OnlyB", plist("OnlyB"));
    world.step({ at: "PUT", run: b.command("sync") });
    a.fails(/another Mac synced first/, "sync");
    assert.equal(world.stepResult().status, 0, world.stepResult().output);
    assert.ok(world.remote().OnlyB && !world.remote().OnlyA);
    assert.match(a.ok("sync"), /Uploaded: OnlyA\nDownloaded: OnlyB\n/);
    b.ok("sync");
    assert.deepEqual(a.layouts(), b.layouts());
  }
});

test("a change on this Mac during a sync is never lost", (t) => {
  const world = new World(t);
  const [a, b] = world.synced({ Work: plist("Work"), Play: plist("Play") }, "a", "b");
  // While GitHub is answering, other commands here don't wait: the lock is free.
  a.write("Work", plist("Work 2"));
  world.step({ at: "git/blobs", run: a.command("duplicate", "Play", "Extra") });
  a.fails(/Changed on this Mac during the sync[^]*Extra/, "sync");
  assert.equal(world.stepResult().status, 0, world.stepResult().output);
  assert.equal(world.remote().Work, plist("Work"), "nothing is uploaded from an outdated reading");

  // An edit to a layout that is being uploaded goes up next time, with no false conflict.
  world.step({ at: "PUT", run: `printf '%s' '${plist("Work 3")}' > '${a.file("Work")}'` });
  assert.match(a.ok("sync"), /Uploaded: Extra, Work/);
  assert.equal(world.remote().Work, plist("Work 2"));
  assert.match(a.ok("sync"), /^Uploaded: Work\n$/);

  // An edit to a layout that is being downloaded is kept, and then is a conflict.
  b.write("New", plist("New"));
  world.step({ at: "PUT", run: `printf '%s' '${plist("Work on b")}' > '${b.file("Work")}'` });
  b.fails(/Changed on this Mac during the sync[^]*Work/, "sync");
  assert.equal(b.layouts().Work, plist("Work on b"));
  assert.ok(world.remote().New && b.layouts().Extra, "the rest of the sync was finished and remembered");
  b.write("New", plist("New 2"));
  assert.doesNotMatch(b.refuses(/Work differs/), /New differs/, "an edit after an unfinished sync is no conflict");

  // So is a layout saved here under a name that is being downloaded, and one deleted meanwhile.
  const c = world.mac("c");
  c.setUp();
  world.step({ at: "git/blobs", run: `printf '%s' '${plist("Play on c")}' > '${c.file("play")}'` });
  c.fails(/Changed on this Mac during the sync[^]*Play/, "sync");
  assert.equal(c.layouts().play, plist("Play on c"));
});

test("turning sync off during a sync stops the upload", (t) => {
  const world = new World(t);
  const [a] = world.synced({ Work: plist("Work") }, "a");
  a.write("Work", plist("Work 2"));
  world.step({ at: "git/blobs", run: a.command("sync", "off") });
  a.fails(/Changed on this Mac during the sync/, "sync");
  assert.equal(world.remote().Work, plist("Work"));
  assert.ok(!fs.existsSync(path.join(a.base, "sync.json")));
});

test("offline, signed out and failing: nothing changes, and the next sync works", (t) => {
  const world = new World(t);
  const [a, b] = world.synced({ Work: plist("Work") }, "a", "b");
  a.write("OnlyA", plist("OnlyA"));
  b.write("OnlyB", plist("OnlyB"));
  b.ok("sync");
  const faults = [
    [{ offline: true }, /Couldn't reach GitHub/], [{ signedOut: true }, /gh auth login/],
    [{ status: 401 }, /gh auth login/], [{ status: 403 }, /refused \(HTTP 403\)/],
    [{ status: 307 }, /HTTP 307/], [{ status: 502 }, /HTTP 502/],
  ];
  for (const at of ["GET repositories/41", "git/trees", "git/blobs", "PUT"]) {
    for (const [fault, message] of faults) {
      const [layouts, remote] = [a.layouts(), world.remote()];
      world.step({ at, ...fault });
      const { output } = a.run(["sync"]);
      assert.match(output, message, `${at} ${JSON.stringify(fault)}`);
      assert.deepEqual([a.layouts(), world.remote()], [layouts, remote]);
    }
  }
  // The upload arrives but its answer doesn't.
  world.step({ at: "PUT", answerLost: true });
  a.fails(/Couldn't reach GitHub/, "sync");
  assert.ok(world.remote().OnlyA);
  const uploads = world.uploads;
  assert.match(a.ok("sync"), /^Downloaded: OnlyB\n$/);
  assert.equal(world.uploads, uploads);
  b.ok("sync");
  assert.deepEqual(a.layouts(), b.layouts());

  const none = a.run(["sync"], { env: { PATH: "/usr/bin:/bin" } });
  assert.match(none.output, /needs the GitHub command line tool/);
});

test("a download that can't be written is tried again", (t) => {
  const world = new World(t);
  const [a, b] = world.synced({ Work: plist("Work") }, "a", "b");
  a.write("New", plist("New"));
  a.ok("sync");
  fs.chmodSync(b.folder, 0o500);
  try { assert.equal(b.run(["sync"]).status, 1); } finally { fs.chmodSync(b.folder, 0o700); }
  assert.match(b.ok("sync"), /^Downloaded: New\n$/);
});

test("uploads nothing unless the repository is the same one, and private", (t) => {
  const changes = {
    public: [(repo) => { repo.private = false; repo.visibility = "public"; }, /isn't private/],
    internal: [(repo) => { repo.visibility = "internal"; }, /isn't private/],
    "contradictory, public": [(repo) => { repo.visibility = "public"; }, /isn't private/],
    "contradictory, not private": [(repo) => { repo.private = false; }, /isn't private/],
    "visibility missing": [(repo) => { delete repo.visibility; }, /can't verify/],
    "private missing": [(repo) => { delete repo.private; }, /can't verify/],
    "private isn't a boolean": [(repo) => { repo.private = 1; }, /can't verify/],
    "another host": [(repo) => { repo.html_url = "https://example.com/me/docks"; }, /can't verify/],
    fork: [(repo) => { repo.fork = true; }, /it is a fork/],
    "holds other files": [(repo) => { repo.files["index.js"] = { mode: "100644", content: "" }; }, /isn't kept only for layouts/],
    renamed: [(repo, github) => { repo.full_name = "me/renamed"; github.redirects["me/docks"] = 41; }, /is called me\/renamed/],
    "answers with another id": [(repo) => { repo.id = 99; }, /can't verify/, true],
    "replaced by another one with its name": [(repo, github) => {
      github.repos[42] = github.repos[41];
      delete github.repos[41];
    }, /refused \(HTTP 404\)/, true],
  };
  for (const [name, [change, message, setupIsFine]] of Object.entries(changes)) {
    const world = new World(t);
    const [a] = world.synced({ Work: plist("Work") }, "a");
    a.write("Work", plist("Work 2"));
    const b = world.mac("b", { Work: plist("Work") });
    world.change(change);
    a.refuses(message);
    if (setupIsFine) continue;
    const { status, output } = b.run(["sync", "setup", "me/docks"], { input: "yes\n" });
    assert.equal(status, 1, name);
    assert.match(output, message);
    assert.ok(!fs.existsSync(path.join(b.base, "sync.json")), name);
  }
});

test("checks the repository again right before an upload", (t) => {
  const world = new World(t);
  const [a] = world.synced({ Work: plist("Work") }, "a");
  a.write("Work", plist("Work 2"));
  const script = `const f=process.env.FAKE_GITHUB+"/github.json",g=JSON.parse(fs.readFileSync(f));`
    + `g.repos[41].private=false;g.repos[41].visibility="public";fs.writeFileSync(f,JSON.stringify(g))`;
  world.step({ at: "git/blobs", run: `'${process.execPath}' -e '${script}'` });
  a.refuses(/isn't private/);
});

test("a renamed repository is used again only after a new setup, which keeps what was synced", (t) => {
  const world = new World(t);
  const [a] = world.synced({ Work: plist("Work"), Play: plist("Play") }, "a");
  a.ok("delete", "Play");
  a.ok("sync");
  world.change((repo, github) => { repo.full_name = "me/renamed"; github.redirects["me/docks"] = 41; });
  a.refuses(/docklayout sync setup me\/renamed/);
  a.setUp("me/renamed");
  assert.match(a.ok("sync"), /Deleted here, still on GitHub: Play/);
  assert.deepEqual(Object.keys(a.layouts()), ["Work"]);
});

test("refuses names that aren't exactly one repository, and docklayout's own", (t) => {
  const world = new World(t);
  const a = world.mac("a");
  for (const name of ["docks", "me/", "/docks", "me/docks/x", "https://github.com/me/docks", "me/..", "me/.", "me/a b",
    "{owner}/{repo}", "me/docks?x=1", "me/d%2Fx", "me/docks#x", "me/dôcks", "nicolas-webdev/docklayout", "Nicolas-Webdev/DockLayout"]) {
    const { status, output } = a.run(["sync", "setup", name], { input: "yes\n" });
    assert.equal(status, 1, name);
    assert.match(output, /Not a GitHub repository name|docklayout's own source repository/);
  }
  assert.equal(world.requests.length, 0);
  const { output } = a.run(["sync", "setup", "Me/Docks"], { input: "yes\n" });
  assert.match(output, /is called me\/docks on GitHub/);
});

test("refuses a snapshot it could not have written", (t) => {
  // A small file that becomes huge when read: each level holds the next one ten times.
  const bomb = `import plistlib,sys
x={"a":"b"}
for _ in range(12): x={"k":[x]*10}
sys.stdout.buffer.write(plistlib.dumps({"persistent-apps":[x]},fmt=plistlib.FMT_BINARY))`;
  const expanding = spawnSync("/usr/bin/python3", ["-I", "-c", bomb], { maxBuffer: 1 << 20 }).stdout;
  assert.ok(expanding.length > 100 && expanding.length < 4096);
  const deep = plist("x", { tile: `<key>x</key>${"<array>".repeat(60)}${"</array>".repeat(60)}` });
  const good = plist("Work");
  const entry = { name: "Work", plist: Buffer.from(good).toString("base64") };
  const bad = {
    "not JSON": "{", "an array": "[]", "another format": snapshot({}, { format: "x" }),
    "a newer version": snapshot({}, { version: 2 }), "an extra key": snapshot({}, { hooks: [] }),
    "an extra entry key": snapshot({}, { layouts: [{ ...entry, path: "/tmp/x" }] }),
    "layouts as an object": snapshot({}, { layouts: { Work: entry.plist } }),
    "a path as a name": snapshot({ "../../x": good }), "a hidden name": snapshot({ ".x": good }),
    "an empty name": snapshot({ "": good }), "the same name twice": snapshot({}, { layouts: [entry, entry] }),
    "names that differ in capitals": snapshot({ Work: good, work: good }),
    "bad base64": snapshot({}, { layouts: [{ name: "Work", plist: "***" }] }),
    "not a plist": snapshot({ Work: "hello" }), "an empty file": snapshot({ Work: "" }),
    "other Dock settings": snapshot({ Work: plist("x", { extra: "<key>autohide</key><true/>" }) }),
    "tiles that aren't dictionaries": snapshot({ Work: good.replace("<array/>", "<array><string>x</string></array>") }),
    "an expanding plist": snapshot({ Work: expanding }), "a deep plist": snapshot({ Work: deep }),
    "one huge layout": snapshot({ Work: plist("x".repeat(1 << 20)) }),
    "too many layouts": snapshot(Object.fromEntries(Array.from({ length: 201 }, (_, i) => [`L${i}`, good]))),
    "a huge file": snapshot({ Work: good }) + " ".repeat(12 << 20),
  };
  const world = new World(t);
  const [a] = world.synced({ Work: good }, "a");
  a.write("New", plist("New"));
  for (const [name, text] of Object.entries(bad)) {
    world.setRemote(text);
    assert.match(a.refuses(/./), /docklayout-layouts\.json on GitHub can't be used/, name);
  }
  for (const mode of ["120000", "100755", "160000", "040000"]) {
    world.setRemote(snapshot({ Work: good }), mode);
    a.refuses(/isn't kept only for layouts/);
  }
  world.setRemote(snapshot({ Work: good }));
  world.step({ at: "git/blobs", corrupt: true });
  a.refuses(/can't verify/);
  a.ok("sync");
});

test("refuses files here that aren't layouts, before contacting GitHub", (t) => {
  const world = new World(t);
  const [a] = world.synced({ Work: plist("Work") }, "a");
  const outside = path.join(world.root, "outside.plist");
  fs.writeFileSync(outside, plist("SECRET"));
  const requests = world.requests.length;
  const bad = {
    link: (file) => fs.symlinkSync(outside, file),
    folder: (file) => fs.mkdirSync(file),
    pipe: (file) => execFileSync("/usr/bin/mkfifo", [file]),
    text: (file) => fs.writeFileSync(file, "hello"),
    dock: (file) => fs.writeFileSync(file, plist("x", { extra: "<key>recent-apps</key><array/>" })),
    huge: (file) => fs.writeFileSync(file, plist("x".repeat(1 << 20))),
    "bad name": (file) => fs.writeFileSync(file, plist("x")),
  };
  for (const [name, make] of Object.entries(bad)) {
    make(a.file(name));
    a.fails(/isn't an ordinary file|isn't a Dock layout/, "sync");
    fs.rmSync(a.file(name), { recursive: true });
  }
  const state = path.join(a.base, "sync.json");
  const good = fs.readFileSync(state, "utf8");
  for (const text of ["", "{}", good.replace('"version" : 1', '"version" : 2'), good.replace("me/docks", "me/docks/../x")]) {
    assert.notEqual(text, good);
    fs.writeFileSync(state, text);
    a.fails(/docklayout sync off/, "sync");
  }
  fs.rmSync(state);
  fs.symlinkSync(outside, state);
  a.fails(/isn't an ordinary file/, "sync");
  assert.equal(world.requests.length, requests);
  assert.deepEqual(world.remote(), { Work: plist("Work") });
});

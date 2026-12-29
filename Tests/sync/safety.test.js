"use strict";

const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { World, plist, snapshot } = require("./world");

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

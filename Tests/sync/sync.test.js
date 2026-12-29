"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { World, binary, plist, snapshot } = require("./world");

test("two Macs exchange layouts, byte for byte", (t) => {
  const world = new World(t);
  const work = binary(plist("Work"));
  const a = world.mac("a", { Work: work, Text: plist("Text") });
  a.setUp();
  assert.equal(world.uploads, 0, "setup uploads nothing");
  assert.match(a.ok("sync"), /Uploaded: Text, Work\n/);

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

test("status says what is set up and when it last synced, without contacting GitHub", (t) => {
  const world = new World(t);
  const a = world.mac("a", { Work: plist("Work") });
  a.fails(/Sync isn't set up/, "sync", "status");
  a.setUp();
  assert.equal(a.ok("sync", "status"), "Repository: me/docks\nNot synced yet on this Mac.\n");
  world.step({ at: "PUT", offline: true });
  a.fails(/Couldn't reach GitHub/, "sync");
  assert.match(a.ok("sync", "status"), /Not synced yet/);
  a.ok("sync");
  const requests = world.requests.length;
  assert.match(a.ok("sync", "status"), /^Repository: me\/docks\nLast synced: .*\d.*\n$/);
  assert.equal(world.requests.length, requests);
  a.ok("sync", "off");
  a.setUp();
  assert.match(a.ok("sync", "status"), /Not synced yet/);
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

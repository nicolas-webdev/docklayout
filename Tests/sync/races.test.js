"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { World, plist } = require("./world");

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
  a.write("Work", plist("Work 2"));
  world.step({ at: "git/blobs", run: a.command("duplicate", "Play", "Extra") });
  a.fails(/Changed on this Mac during the sync[^]*Extra/, "sync");
  assert.equal(world.stepResult().status, 0, world.stepResult().output);
  assert.equal(world.remote().Work, plist("Work"), "nothing is uploaded from an outdated reading");

  world.step({ at: "PUT", run: `printf '%s' '${plist("Work 3")}' > '${a.file("Work")}'` });
  assert.match(a.ok("sync"), /Uploaded: Extra, Work/);
  assert.equal(world.remote().Work, plist("Work 2"));
  assert.match(a.ok("sync"), /^Uploaded: Work\n$/);

  b.write("New", plist("New"));
  world.step({ at: "PUT", run: `printf '%s' '${plist("Work on b")}' > '${b.file("Work")}'` });
  b.fails(/Changed on this Mac during the sync[^]*Work/, "sync");
  assert.equal(b.layouts().Work, plist("Work on b"));
  assert.ok(world.remote().New && b.layouts().Extra, "the rest of the sync was finished and remembered");
  b.write("New", plist("New 2"));
  assert.doesNotMatch(b.refuses(/Work differs/), /New differs/, "an edit after an unfinished sync is no conflict");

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

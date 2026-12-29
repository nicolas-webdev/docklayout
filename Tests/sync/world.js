"use strict";

const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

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

module.exports = { World, binary, plist, snapshot };

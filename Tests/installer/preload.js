"use strict";
// Loaded into the installer under test: GitHub and injected rename failures.
const crypto = require("crypto");
const fs = require("fs");
const path = require("path");

global.fetch = async (url) => {
  const dmg = fs.readFileSync(process.env.FIXTURE_DMG);
  if (url.includes("api.github.com")) {
    const digest = process.env.FIXTURE_DIGEST || `sha256:${crypto.createHash("sha256").update(dmg).digest("hex")}`;
    const assets = [{ name: `DockLayout-${process.env.FIXTURE_TAG.slice(1)}.dmg`, browser_download_url: "fixture:dmg", digest }];
    return { ok: true, json: async () => ({ tag_name: process.env.FIXTURE_TAG, assets }) };
  }
  return { ok: true, arrayBuffer: async () => dmg };
};

// On the first rename that puts an app in place: "fail" throws, "kill" dies, and
// "pause" waits for the test to create a file, then goes on ("pause-fail" then throws).
const mode = process.env.FIXTURE_RENAME;
if (mode) {
  const rename = fs.renameSync;
  let armed = true;
  fs.renameSync = (from, to) => {
    if (armed && path.basename(from) === "new.app" && ["Dock Layout.app", "RubberDock.app"].includes(path.basename(to))) {
      armed = false;
      if (mode === "kill") {
        process.kill(process.pid, "SIGKILL");
      }
      if (mode.startsWith("pause")) {
        fs.writeFileSync(process.env.FIXTURE_PAUSED, "");
        while (!fs.existsSync(process.env.FIXTURE_RESUME)) {
          Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 20);
        }
      }
      if (mode.endsWith("fail")) {
        throw new Error("injected rename failure");
      }
    }
    return rename(from, to);
  };
}

// Dies at the first delete in the Applications folder.
if (process.env.FIXTURE_RM_KILLS) {
  const rm = fs.rmSync;
  fs.rmSync = (file, options) => {
    if (file.startsWith(process.env.FIXTURE_RM_KILLS) && fs.existsSync(file)) {
      process.kill(process.pid, "SIGKILL");
    }
    return rm(file, options);
  };
}

if (process.env.FIXTURE_FOREIGN_OWNER) {
  const lstat = fs.lstatSync;
  fs.lstatSync = (file, ...args) => {
    const result = lstat(file, ...args);
    if (result && file === process.env.FIXTURE_FOREIGN_OWNER) result.uid += 1;
    return result;
  };
}

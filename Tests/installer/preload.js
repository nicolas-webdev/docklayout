"use strict";
// Loaded into the installer under test: GitHub and injected rename failures.
const crypto = require("crypto");
const fs = require("fs");
const path = require("path");

global.fetch = async (url) => {
  const dmg = fs.readFileSync(process.env.FIXTURE_DMG);
  if (url.includes("api.github.com")) {
    const digest = process.env.FIXTURE_DIGEST || `sha256:${crypto.createHash("sha256").update(dmg).digest("hex")}`;
    const assets = [{ name: "DockLayout.dmg", browser_download_url: "fixture:dmg", digest }];
    return { ok: true, json: async () => ({ tag_name: process.env.FIXTURE_TAG, assets }) };
  }
  return { ok: true, arrayBuffer: async () => dmg };
};

// Fails (or dies) on the first rename that puts a new app in place.
if (process.env.FIXTURE_RENAME) {
  const rename = fs.renameSync;
  let armed = true;
  fs.renameSync = (from, to) => {
    if (armed && path.basename(to) === "Dock Layout.app") {
      armed = false;
      if (process.env.FIXTURE_RENAME === "kill") {
        process.kill(process.pid, "SIGKILL");
      }
      throw new Error("injected rename failure");
    }
    return rename(from, to);
  };
}

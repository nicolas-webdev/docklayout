#!/usr/bin/env node
"use strict";

// npx github:nicolas-webdev/docklayout              install (or update) the app
// npx github:nicolas-webdev/docklayout uninstall    remove it
// npx github:nicolas-webdev/docklayout <command>    run the docklayout command
//
// Installs the same native app as the DMG on the releases page, downloaded
// from the latest GitHub release.

const { spawn, spawnSync } = require("child_process");
const crypto = require("crypto");
const fs = require("fs");
const os = require("os");
const path = require("path");

const repo = "nicolas-webdev/docklayout";
const bundleId = "com.nicolaswebdev.docklayout";
const appName = "Dock Layout.app";
const home = os.homedir();
const appDirs = ["/Applications", path.join(home, "Applications")];
const binLink = path.join(home, ".local", "bin", "docklayout");
const completion = path.join(home, ".config", "docklayout", "zsh", "_docklayout");
// Where the npx install put its files before 0.3.
const legacySupport = path.join(home, "Library", "Application Support", "docklayout");

/** Undoes temporary state (a mounted DMG, staging folders), newest first. */
const cleanups = [];
function cleanUp() {
  while (cleanups.length > 0) {
    try {
      cleanups.pop()();
    } catch (error) {
      console.warn(`Couldn't clean up: ${error.message}`);
    }
  }
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { stdio: ["ignore", "inherit", "inherit"], encoding: "utf8", ...options });
  if (result.status !== 0) {
    throw new Error(`${command} ${args[0]} failed${result.error ? `: ${result.error.message}` : "."}`);
  }
  return result.stdout;
}

function output(command, args) {
  const result = spawnSync(command, args, { stdio: ["ignore", "pipe", "ignore"], encoding: "utf8", timeout: 60000 });
  return result.status === 0 ? result.stdout.trim() : undefined;
}

function lstat(file) {
  return fs.lstatSync(file, { throwIfNoEntry: false });
}

function helper(app) {
  return path.join(app, "Contents", "Helpers", "docklayout");
}

function infoValue(app, key) {
  return output("plutil", ["-extract", key, "raw", "-o", "-", path.join(app, "Contents", "Info.plist")]);
}

/** A real Dock Layout bundle, not a link or another app with the same name. */
function isOurApp(app) {
  const stat = lstat(app);
  return Boolean(stat && stat.isDirectory()) && infoValue(app, "CFBundleIdentifier") === bundleId;
}

function installedApp() {
  return appDirs.map((dir) => path.join(dir, appName)).find(isOurApp);
}

function checkMac() {
  if (process.platform !== "darwin") {
    throw new Error("docklayout only works on macOS.");
  }
  // Darwin 22 is macOS 13.
  if (parseInt(os.release(), 10) < 22) {
    throw new Error("Dock Layout needs macOS 13 or newer.");
  }
}

// MARK: Download

async function latestDmg() {
  const response = await fetch(`https://api.github.com/repos/${repo}/releases/latest`, {
    headers: { Accept: "application/vnd.github+json", "User-Agent": "docklayout-installer" },
  });
  if (!response.ok) {
    throw new Error(`Couldn't look up the latest release (HTTP ${response.status}).`);
  }
  const release = await response.json();
  const asset = (release.assets || []).find((item) => item.name.endsWith(".dmg"));
  if (!asset) {
    throw new Error(`The latest release (${release.tag_name}) has no DMG yet. Try again in a few minutes.`);
  }
  return { version: release.tag_name.replace(/^v/, ""), url: asset.browser_download_url, digest: asset.digest };
}

async function download(release, file) {
  const response = await fetch(release.url, { headers: { "User-Agent": "docklayout-installer" } });
  if (!response.ok) {
    throw new Error(`Download failed (HTTP ${response.status}).`);
  }
  const data = Buffer.from(await response.arrayBuffer());
  const digest = `sha256:${crypto.createHash("sha256").update(data).digest("hex")}`;
  if (release.digest && release.digest !== digest) {
    throw new Error("The download doesn't match the checksum GitHub lists for it. Run this again.");
  }
  fs.writeFileSync(file, data);
}

// MARK: Replace the app

function destination() {
  const existing = installedApp();
  if (existing) {
    return path.dirname(existing);
  }
  try {
    fs.accessSync(appDirs[0], fs.constants.W_OK);
    return appDirs[0];
  } catch {
    return appDirs[1];
  }
}

// Each run keeps its temporary copies next to the app, in a folder of its own:
//   new.app       the download, until it is in place
//   previous.app  the old app, until the new one is in place
//   discard.app   a copy being deleted
//   owner         proves this installer made the folder
// Only these are ever deleted, and only beside a valid owner file, so a folder
// that merely has a similar name is never touched. uninstall.sh does the same.
const workPrefix = ".docklayout-install-";
const ownerText = `${bundleId} temporary files\n`;

function makeWork(dir) {
  const work = fs.mkdtempSync(path.join(dir, workPrefix));
  fs.writeFileSync(path.join(work, "owner"), ownerText, { flag: "wx" });
  return work;
}

function isOurWork(work) {
  const folder = lstat(work);
  const owner = lstat(path.join(work, "owner"));
  return Boolean(
    folder && folder.isDirectory() && folder.uid === process.getuid() &&
    owner && owner.isFile() && fs.readFileSync(path.join(work, "owner"), "utf8") === ownerText
  );
}

function discard(app, work) {
  const condemned = path.join(work, "discard.app");
  fs.rmSync(condemned, { recursive: true, force: true });
  // Renamed first, so a delete that is cut off can be finished by the next run.
  fs.renameSync(app, condemned);
  fs.rmSync(condemned, { recursive: true, force: true });
}

/**
 * Puts the old app back if its place is empty, then removes this run's files.
 * Returns whether it put the app back. Call with the install lock held.
 */
function settle(work, app) {
  if (!isOurWork(work)) {
    return false;
  }
  const previous = path.join(work, "previous.app");
  let restored = false;
  if (isOurApp(previous)) {
    if (!lstat(app)) {
      fs.renameSync(previous, app);
      restored = true;
    } else if (isOurApp(app)) {
      discard(previous, work);
    }
  }
  for (const name of ["new.app", "discard.app"]) {
    fs.rmSync(path.join(work, name), { recursive: true, force: true });
  }
  if (fs.readdirSync(work).join() === "owner") {
    fs.unlinkSync(path.join(work, "owner"));
    fs.rmdirSync(work);
  }
  return restored;
}

/** Finishes what an install or uninstall killed halfway left behind. */
function recover() {
  for (const dir of appDirs) {
    for (const name of lstat(dir) ? fs.readdirSync(dir) : []) {
      if (name.startsWith(workPrefix) && settle(path.join(dir, name), path.join(dir, appName))) {
        console.log("Put back the app from an install that didn't finish.");
      }
    }
  }
}

/**
 * Makes installs and uninstalls take turns, uninstall.sh included. Node can't
 * lock files, so a zsh holds the lock until its input closes, which happens
 * however this process ends. The signals it ignores are a Ctrl-C meant for us.
 */
async function lock() {
  const file = path.join(home, "Library", "Caches", bundleId, "install.lock");
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const script = `
    trap '' INT TERM HUP
    zmodload zsh/system && : >> "$1" || exit 1
    zsystem flock -t 0 "$1" 2>/dev/null || { print busy; exit }
    print locked
    read -r`;
  const holder = spawn("/bin/zsh", ["-fc", script, "lock", file], { stdio: ["pipe", "pipe", "inherit"] });
  const answer = await new Promise((resolve, reject) => {
    holder.on("error", reject);
    holder.on("close", () => resolve(""));
    holder.stdout.once("data", (data) => resolve(data.toString().trim()));
  });
  if (answer === "busy") {
    throw new Error("Another Dock Layout install or uninstall is already running. Wait for it, then run this again.");
  }
  if (answer !== "locked") {
    throw new Error(`Couldn't lock ${file}. Nothing was changed.`);
  }
  // First in, last out: everything else is cleaned up while still locked.
  cleanups.unshift(() => holder.stdin.end());
}

function validate(app, version) {
  const problem = (what) => new Error(`The downloaded app ${what}. Nothing was installed.`);
  if (!isOurApp(app)) {
    throw problem("isn't Dock Layout");
  }
  if (infoValue(app, "CFBundleShortVersionString") !== version) {
    throw problem(`isn't version ${version}`);
  }
  if (output("codesign", ["--verify", "--deep", "--strict", app]) === undefined) {
    throw problem("is damaged");
  }
  fs.accessSync(path.join(app, "Contents", "MacOS", "DockLayout"), fs.constants.X_OK);
  if (output(helper(app), ["--version"]) !== version) {
    throw problem("doesn't run on this Mac");
  }
}

// Asks the copy running from this exact bundle to quit, the same way its Quit
// menu item does, and waits. Prints none, quit, or running.
const quitScript = `
ObjC.import("AppKit");
function run([id, bundle]) {
  const resolve = (url) => url.URLByResolvingSymlinksInPath.path.js;
  const target = resolve($.NSURL.fileURLWithPath(bundle));
  const find = () => $.NSRunningApplication.runningApplicationsWithBundleIdentifier(id).js
    .filter((app) => !app.bundleURL.isNil() && resolve(app.bundleURL) === target);
  const apps = find();
  if (apps.length === 0) return "none";
  apps.forEach((app) => app.terminate);
  for (let i = 0; i < 100 && find().length > 0; i++) {
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));
  }
  return find().length > 0 ? "running" : "quit";
}`;

/** Returns whether the app was running. Throws if it wouldn't quit. */
function quit(app) {
  const state = output("osascript", ["-l", "JavaScript", "-e", quitScript, bundleId, app]);
  if (state !== "none" && state !== "quit") {
    throw new Error("Couldn't quit Dock Layout. Quit it from its menu, then run this again.");
  }
  return state === "quit";
}

/** Quits the app, and checks that what is there afterwards is still ours to move. */
function quitForRemoval(app) {
  const wasRunning = quit(app);
  if (!isOurApp(app)) {
    throw new Error(`${app} was changed by something else. It was left alone.`);
  }
  return wasRunning;
}

/** Swaps in the new app by renaming. If that fails, the old app is put back. */
function replace(work, app) {
  const staged = path.join(work, "new.app");
  const previous = path.join(work, "previous.app");
  const hadApp = Boolean(lstat(app));
  const wasRunning = hadApp && quitForRemoval(app);
  try {
    if (hadApp) {
      fs.renameSync(app, previous);
    }
    if (lstat(app)) {
      throw new Error(`Something else was put at ${app}.`);
    }
    fs.renameSync(staged, app);
  } catch (error) {
    if (hadApp && lstat(previous)) {
      if (lstat(app)) {
        throw new Error(
          `${error.message}\nYour old Dock Layout is safe in ${previous}\n` +
            `Move ${app} away and run this again to put it back.`
        );
      }
      fs.renameSync(previous, app);
    }
    if (wasRunning) {
      spawnSync("open", [app]);
    }
    throw error;
  }
}

// MARK: Terminal command

function linkTarget(link) {
  const stat = lstat(link);
  return stat && stat.isSymbolicLink() ? path.resolve(path.dirname(link), fs.readlinkSync(link)) : undefined;
}

function linkCommand(app) {
  const target = linkTarget(binLink);
  const ours = target && (target.endsWith(helper(`/${appName}`)) || target.startsWith(legacySupport + path.sep));
  if (lstat(binLink) && !ours) {
    console.warn(`Left ${binLink} alone: this installer didn't make it. The command is at ${helper(app)}`);
    return;
  }
  fs.mkdirSync(path.dirname(binLink), { recursive: true });
  const fresh = `${binLink}.${process.pid}`;
  fs.symlinkSync(helper(app), fresh);
  fs.renameSync(fresh, binLink);
}

function isOurCompletion() {
  const stat = lstat(completion);
  return Boolean(stat && stat.isFile()) && fs.readFileSync(completion, "utf8").startsWith("#compdef docklayout");
}

function copyCompletion(app) {
  if (lstat(completion) && !isOurCompletion()) {
    console.warn(`Left ${completion} alone: this installer didn't make it.`);
    return;
  }
  fs.mkdirSync(path.dirname(completion), { recursive: true });
  fs.copyFileSync(path.join(app, "Contents", "Resources", "completions", "_docklayout"), completion);
}

function zshrcMentionsCompletion() {
  try {
    return fs.readFileSync(path.join(home, ".zshrc"), "utf8").includes("docklayout/zsh");
  } catch {
    return false;
  }
}

/** For steps after the app is in place: a failure there doesn't undo the install. */
function attempt(what, step) {
  try {
    step();
  } catch (error) {
    console.warn(`Couldn't ${what}: ${error.message}`);
  }
}

// MARK: Commands

async function install() {
  checkMac();
  await lock();
  recover();
  const dir = destination();
  const app = path.join(dir, appName);
  if (lstat(app) && !isOurApp(app)) {
    throw new Error(`${app} isn't a Dock Layout app this installer can replace. Move it away, then run this again.`);
  }

  const release = await latestDmg();
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "docklayout-"));
  cleanups.push(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const dmg = path.join(tmp, "DockLayout.dmg");
  const mount = path.join(tmp, "mount");
  console.log(`Downloading Dock Layout ${release.version}…`);
  await download(release, dmg);

  // Staged next to the destination, so the swap is a rename on one disk.
  fs.mkdirSync(dir, { recursive: true });
  const work = makeWork(dir);
  cleanups.push(() => settle(work, app));
  const staged = path.join(work, "new.app");
  fs.mkdirSync(mount);
  run("hdiutil", ["attach", dmg, "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", mount]);
  cleanups.push(() => {
    if (output("hdiutil", ["detach", mount, "-quiet"]) === undefined) {
      run("hdiutil", ["detach", mount, "-force", "-quiet"]);
    }
  });
  // ditto keeps the bundle's code signature intact.
  run("ditto", [path.join(mount, appName), staged]);
  validate(staged, release.version);
  replace(work, app);

  attempt("link the docklayout command", () => linkCommand(app));
  attempt("copy the tab completion", () => copyCompletion(app));
  // On first launch the app turns on Start at Login and cleans up the
  // pre-0.3 npx install (its login agent and Python script).
  attempt("open the app, so open it yourself", () => run("open", [app]));

  console.log(`Dock Layout ${release.version} is installed in ${dir}. Look for the dock icon in the menu bar.`);
  console.log("Click it to switch, or to save the Dock you have now.");
  console.log("");
  console.log("Terminal:");
  console.log("  docklayout save Work");
  console.log("  docklayout load Work");
  if (!(process.env.PATH || "").split(":").includes(path.dirname(binLink))) {
    console.log("");
    console.log("If your shell can't find docklayout, add this to ~/.zshrc:");
    console.log('  export PATH="$HOME/.local/bin:$PATH"');
  }
  if (!zshrcMentionsCompletion()) {
    console.log("");
    console.log("For tab completion in zsh (optional), add this to ~/.zshrc:");
    console.log("  fpath=(~/.config/docklayout/zsh $fpath)");
    console.log("  autoload -Uz compinit && compinit");
  }
}

function removeIfEmpty(dir) {
  try {
    fs.rmdirSync(dir);
  } catch {
    // Missing, or something else lives there.
  }
}

/** The 0.2 command was a Python script that starts with this description. */
function isLegacyCommand(file) {
  const stat = lstat(file);
  return Boolean(stat && stat.isFile()) && fs.readFileSync(file, "utf8").includes('"""Save and load macOS Dock layouts.');
}

async function uninstall() {
  checkMac();
  await lock();
  recover();
  for (const dir of appDirs) {
    const app = path.join(dir, appName);
    if (isOurApp(app)) {
      quitForRemoval(app);
      const work = makeWork(dir);
      discard(app, work);
      settle(work, app);
    } else if (lstat(app)) {
      console.warn(`Left ${app} alone: it isn't a Dock Layout app this installer made.`);
    }
  }

  const target = linkTarget(binLink);
  if (target && (appDirs.some((dir) => target === helper(path.join(dir, appName))) || target.startsWith(legacySupport + path.sep))) {
    fs.unlinkSync(binLink);
  }
  if (isOurCompletion()) {
    fs.unlinkSync(completion);
  }
  removeIfEmpty(path.dirname(completion));

  // Left behind by the pre-0.3 npx install.
  spawnSync("launchctl", ["bootout", `gui/${process.getuid()}/${bundleId}`], { stdio: "ignore" });
  fs.rmSync(path.join(home, "Library", "LaunchAgents", `${bundleId}.plist`), { force: true });
  if (isOurApp(path.join(legacySupport, "DockLayout.app"))) {
    fs.rmSync(path.join(legacySupport, "DockLayout.app"), { recursive: true, force: true });
  }
  if (isLegacyCommand(path.join(legacySupport, "docklayout"))) {
    fs.unlinkSync(path.join(legacySupport, "docklayout"));
  }
  removeIfEmpty(legacySupport);

  console.log("Removed Dock Layout.");
  console.log("Saved layouts are still in ~/.config/docklayout/layouts");
  if (zshrcMentionsCompletion()) {
    console.log("You can also delete the docklayout lines from ~/.zshrc.");
  }
}

function forward(args) {
  checkMac();
  const app = installedApp();
  if (!app) {
    throw new Error("Dock Layout isn't installed. Install it with: npx github:nicolas-webdev/docklayout");
  }
  const result = spawnSync(helper(app), args, { stdio: "inherit" });
  process.exitCode = result.status === null ? 1 : result.status;
}

async function main(args) {
  if (args.length > 0 && args[0] !== "uninstall") {
    forward(args);
    return;
  }
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) {
    process.once(signal, () => {
      cleanUp();
      process.exit(1);
    });
  }
  await (args[0] === "uninstall" ? uninstall() : install());
}

main(process.argv.slice(2))
  .catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  })
  .finally(cleanUp);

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
const appName = "RubberDock.app";
const oldAppName = "Dock Layout.app";
const appNames = [appName, oldAppName];
const home = os.homedir();
const appDirs = ["/Applications", path.join(home, "Applications")];
const appPaths = appDirs.flatMap((dir) => appNames.map((name) => path.join(dir, name)));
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

/** Verify bundle identity without following an app symlink. */
function isOurApp(app) {
  const stat = lstat(app);
  return Boolean(stat && stat.isDirectory()) && infoValue(app, "CFBundleIdentifier") === bundleId;
}

function ownsApp(app) {
  return lstat(app)?.uid === process.getuid() && isOurApp(app);
}

function singleInstalledApp() {
  const occupied = appPaths.filter((app) => lstat(app));
  if (occupied.length > 1) {
    throw new Error(`Multiple install paths are occupied:\n${occupied.join("\n")}\nQuit any old copy and move the extra app aside before trying again.`);
  }
  return occupied[0];
}

function checkMac() {
  if (process.platform !== "darwin") {
    throw new Error("docklayout only works on macOS.");
  }
  // Darwin 22 is macOS 13.
  if (parseInt(os.release(), 10) < 22) {
    throw new Error("RubberDock needs macOS 13 or newer.");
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

function destination(existing) {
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
//   original and destination record the allowed app names for recovery
//   candidate     inode of the staged app, unchanged by a same-volume rename
// Only these are ever deleted, and only beside a valid owner file, so a folder
// that merely has a similar name is never touched. uninstall.sh does the same.
const workPrefix = ".rubberdock-install-";
const oldWorkPrefix = ".docklayout-install-";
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

function journalValue(work, name) {
  const file = path.join(work, name);
  return lstat(file)?.isFile() ? fs.readFileSync(file, "utf8") : undefined;
}

function journalApp(work, key) {
  const name = path.basename(work).startsWith(oldWorkPrefix) ? oldAppName : journalValue(work, key);
  if (!appNames.includes(name)) {
    throw new Error(`Can't read ${key} in ${work}. The recovery files were left in place.`);
  }
  return path.join(path.dirname(work), name);
}

/**
 * Puts the old app back if its place is empty, then removes this run's files.
 * Returns whether it put the app back. Call with the install lock held.
 */
function settle(work) {
  if (!isOurWork(work)) {
    return false;
  }
  const previous = path.join(work, "previous.app");
  let restored = false;
  if (lstat(previous)) {
    const original = journalApp(work, "original");
    const app = journalApp(work, "destination");
    const candidate = path.basename(work).startsWith(workPrefix) ? journalValue(work, "candidate") : undefined;
    if (!ownsApp(previous)) {
      throw new Error(`The recovery copy in ${work} was left alone. Inspect that folder before retrying.`);
    }
    if (ownsApp(app) && String(lstat(app).ino) === candidate && (original === app || !lstat(original))) {
      discard(previous, work);
    } else if (!lstat(original)) {
      fs.renameSync(previous, original);
      restored = true;
    } else {
      throw new Error(`Your old app is safe in ${previous}. Move the copy at ${original} aside before retrying.`);
    }
  }
  if (path.basename(work).startsWith(workPrefix)) {
    for (const name of ["original", "destination", "candidate"]) {
      if (journalValue(work, name) !== undefined) {
        fs.unlinkSync(path.join(work, name));
      }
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
      if ([workPrefix, oldWorkPrefix].some((prefix) => name.startsWith(prefix)) && settle(path.join(dir, name))) {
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
    throw new Error("Another RubberDock install or uninstall is already running. Wait for it, then run this again.");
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
    throw problem("isn't RubberDock");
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
    throw new Error("Couldn't quit RubberDock. Quit it from its menu, then run this again.");
  }
  return state === "quit";
}

/** Quits the app, and checks that what is there afterwards is still ours to move. */
function quitForRemoval(app) {
  const before = lstat(app);
  if (!ownsApp(app)) {
    throw new Error(`${app} isn't a RubberDock install owned by this user. It was left alone.`);
  }
  const wasRunning = quit(app);
  const after = lstat(app);
  if (!ownsApp(app) || before.dev !== after.dev || before.ino !== after.ino) {
    throw new Error(`${app} was changed by something else. It was left alone.`);
  }
  return wasRunning;
}

/** Swaps in the new app by renaming. If that fails, the old app is put back. */
function replace(work, app, original) {
  const staged = path.join(work, "new.app");
  const previous = path.join(work, "previous.app");
  for (const [key, value] of Object.entries({
    original: path.basename(original || app),
    destination: path.basename(app),
    candidate: String(lstat(staged).ino),
  })) {
    fs.writeFileSync(path.join(work, key), value, { flag: "wx" });
  }

  if (singleInstalledApp() !== original) {
    throw new Error("An occupied install path changed while downloading. Nothing was replaced.");
  }
  const wasRunning = original ? quitForRemoval(original) : false;
  try {
    if (singleInstalledApp() !== original) {
      throw new Error("An occupied install path changed while quitting. Nothing was replaced.");
    }
    if (original) {
      fs.renameSync(original, previous);
    }
    if (lstat(app)) {
      throw new Error(`Something else was put at ${app}.`);
    }
    fs.renameSync(staged, app);
  } catch (error) {
    const restored = settle(work);
    if (wasRunning && (restored || ownsApp(original))) {
      spawnSync("open", [original]);
    }
    throw error;
  }
}

// MARK: Terminal command

function linkTarget(link) {
  const stat = lstat(link);
  return stat && stat.isSymbolicLink() ? path.resolve(path.dirname(link), fs.readlinkSync(link)) : undefined;
}

function linkCommand(app, original) {
  const target = linkTarget(binLink);
  const old = path.join(path.dirname(app), oldAppName);
  const managed = [helper(app), original && helper(original), path.join(legacySupport, "docklayout")];
  if (!lstat(old)) {
    managed.push(helper(old));
  }
  const ours = target && managed.includes(target);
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
  const original = singleInstalledApp();
  if (original && !ownsApp(original)) {
    throw new Error(`${original} isn't a RubberDock install owned by this user. It was left alone.`);
  }
  const dir = destination(original);

  const release = await latestDmg();
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "docklayout-"));
  cleanups.push(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const dmg = path.join(tmp, "DockLayout.dmg");
  const mount = path.join(tmp, "mount");
  console.log(`Downloading RubberDock ${release.version}…`);
  await download(release, dmg);

  // Staged next to the destination, so the swap is a rename on one disk.
  fs.mkdirSync(dir, { recursive: true });
  const work = makeWork(dir);
  cleanups.push(() => settle(work));
  const staged = path.join(work, "new.app");
  fs.mkdirSync(mount);
  run("hdiutil", ["attach", dmg, "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", mount]);
  cleanups.push(() => {
    if (output("hdiutil", ["detach", mount, "-quiet"]) === undefined) {
      run("hdiutil", ["detach", mount, "-force", "-quiet"]);
    }
  });
  const payloads = appNames.filter((name) => lstat(path.join(mount, name)));
  if (payloads.length !== 1) {
    throw new Error("The downloaded disk image must contain exactly one RubberDock or legacy Dock Layout app.");
  }
  const [payload] = payloads;
  // A new bootstrap also works against the published legacy release, without
  // renaming a RubberDock installation back to its old name.
  const app = path.join(dir, original && path.basename(original) === appName ? appName : payload);
  const source = path.join(mount, payload);
  if (!isOurApp(source)) {
    throw new Error("The downloaded disk image contains an unrecognized app.");
  }
  // ditto keeps the bundle's code signature intact.
  run("ditto", [source, staged]);
  validate(staged, release.version);
  replace(work, app, original);

  attempt("link the docklayout command", () => linkCommand(app, original));
  attempt("copy the tab completion", () => copyCompletion(app));
  // On first launch the app turns on Start at Login and cleans up the
  // pre-0.3 npx install (its login agent and Python script).
  attempt("open the app, so open it yourself", () => run("open", [app]));

  console.log(`RubberDock ${release.version} is installed in ${dir}. Look for the dock icon in the menu bar.`);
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
  const app = singleInstalledApp();
  if (app && ownsApp(app)) {
    quitForRemoval(app);
    if (singleInstalledApp() !== app) {
      throw new Error("An occupied install path changed while quitting. Nothing was removed.");
    }
    const work = makeWork(path.dirname(app));
    discard(app, work);
    settle(work);
  } else if (app) {
    console.warn(`Left ${app} alone: it isn't a RubberDock install owned by this user.`);
  }

  const target = linkTarget(binLink);
  if (target && (appPaths.some((candidate) => target === helper(candidate) && !lstat(candidate)) ||
                 target === path.join(legacySupport, "docklayout"))) {
    fs.unlinkSync(binLink);
  }
  if (isOurCompletion()) {
    fs.unlinkSync(completion);
  }
  removeIfEmpty(path.dirname(completion));

  // Left behind by the pre-0.3 npx install.
  spawnSync("launchctl", ["bootout", `gui/${process.getuid()}/${bundleId}`], { stdio: "ignore" });
  fs.rmSync(path.join(home, "Library", "LaunchAgents", `${bundleId}.plist`), { force: true });
  if (ownsApp(path.join(legacySupport, "DockLayout.app"))) {
    fs.rmSync(path.join(legacySupport, "DockLayout.app"), { recursive: true, force: true });
  }
  if (isLegacyCommand(path.join(legacySupport, "docklayout"))) {
    fs.unlinkSync(path.join(legacySupport, "docklayout"));
  }
  removeIfEmpty(legacySupport);

  console.log("Removed RubberDock.");
  console.log("Saved layouts are still in ~/.config/docklayout/layouts");
  if (zshrcMentionsCompletion()) {
    console.log("You can also delete the docklayout lines from ~/.zshrc.");
  }
}

function forward(args) {
  checkMac();
  const app = singleInstalledApp();
  if (!app || !isOurApp(app)) {
    throw new Error("RubberDock isn't installed. Install it with: npx github:nicolas-webdev/docklayout");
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

// Stands in for `gh api` against GitHub.com, for sync.test.js only. It keeps
// repositories in a JSON file and prints what gh 2.92 prints with --include.
"use strict";

const crypto = require("crypto");
const fs = require("fs");
const { spawnSync } = require("child_process");

const root = process.env.FAKE_GITHUB;
const load = () => JSON.parse(fs.readFileSync(`${root}/github.json`, "utf8"));
const save = (github) => fs.writeFileSync(`${root}/github.json`, JSON.stringify(github));
const blobHash = (data) =>
  crypto.createHash("sha1").update(`blob ${data.length}\0`).update(data).digest("hex");

function respond(status, body) {
  const text = { 200: "OK", 201: "Created", 404: "Not Found", 409: "Conflict" }[status] || "Status";
  fs.writeSync(1, `HTTP/2.0 ${status} ${text}\nContent-Type: application/json; charset=utf-8\r\nServer: github.com\r\n\r\n`);
  const bytes = Buffer.from(JSON.stringify(body));
  for (let at = 0; at < bytes.length; ) at += fs.writeSync(1, bytes, at);
  if (status > 299) fs.writeSync(2, `gh: ${body.message} (HTTP ${status})\n`);
  process.exit(status > 299 ? 1 : 0);
}

const [api, hostFlag, host, include, methodFlag, method, path, ...rest] = process.argv.slice(2);
const expected = method === "PUT" ? "--input -" : "";
if (`${api} ${hostFlag} ${host} ${include} ${methodFlag}` !== "api --hostname github.com --include --method"
  || rest.join(" ") !== expected || process.cwd() !== "/"
  || ["GH_HOST", "GH_REPO", "GH_DEBUG", "CLICOLOR_FORCE"].some((name) => name in process.env)) {
  console.error("unexpected use of gh");
  process.exit(64);
}
const body = method === "PUT" ? fs.readFileSync(0, "utf8") : "";
fs.appendFileSync(`${root}/requests.jsonl`, JSON.stringify({ method, path, body }) + "\n");

// A step a test asked for: something that happens, or goes wrong, at this request.
let github = load();
const index = github.steps.findIndex((step) => `${method} ${path}`.includes(step.at));
const step = index < 0 ? {} : github.steps.splice(index, 1)[0];
save(github);
if (step.run) {
  const { status, stderr, stdout } = spawnSync("/bin/zsh", ["-fc", step.run], { encoding: "utf8", timeout: 20000 });
  fs.writeFileSync(`${root}/step.json`, JSON.stringify({ status, output: stdout + stderr }));
  github = load();
}
if (step.offline) {
  console.error("error connecting to api.github.com");
  process.exit(1);
}
if (step.signedOut) process.exit(4);
if (step.status) respond(step.status, { message: "Something else" });

const byName = (name) => {
  const id = Object.keys(github.repos).find((id) => github.repos[id].full_name.toLowerCase() === name.toLowerCase());
  // GitHub redirects an old name, and gh follows without saying so.
  return id || github.redirects[name];
};
const [, kind, rest1] = path.match(/^(repos|repositories)\/(.+)$/) || respond(404, { message: "Not Found" });
const id = kind === "repos" ? byName(rest1) : rest1.split("/")[0];
const endpoint = kind === "repos" ? "" : rest1.split("/").slice(1).join("/");
const repo = github.repos[id];
if (!repo) respond(404, { message: "Not Found" });
const { files, ...metadata } = repo;

if (method === "GET" && endpoint === "") {
  respond(200, { id: Number(id), html_url: `https://github.com/${repo.full_name}`, default_branch: "main", ...metadata });
}
if (method === "GET" && endpoint === "git/trees/HEAD") {
  if (Object.keys(files).length === 0) respond(409, { message: "Git Repository is empty." });
  const tree = Object.entries(files).map(([path, { mode, content }]) => {
    const data = Buffer.from(content, "base64");
    return { path, mode, type: "blob", sha: blobHash(data), size: data.length };
  });
  respond(200, { sha: "0".repeat(40), tree, truncated: false });
}
if (method === "GET" && endpoint.startsWith("git/blobs/")) {
  const sha = endpoint.slice("git/blobs/".length);
  const file = Object.values(files).find((file) => blobHash(Buffer.from(file.content, "base64")) === sha);
  if (!file) respond(404, { message: "Not Found" });
  const content = step.corrupt ? Buffer.from("{}").toString("base64") : file.content;
  respond(200, { sha, encoding: "base64", content: content.replace(/.{60}/g, "$&\n") });
}
if (method === "PUT" && endpoint === "contents/docklayout-layouts.json") {
  const { content, sha } = JSON.parse(body);
  const current = files["docklayout-layouts.json"];
  if (current && !sha) respond(422, { message: 'Invalid request.\n\n"sha" wasn\'t supplied.' });
  if (sha && (!current || blobHash(Buffer.from(current.content, "base64")) !== sha)) {
    respond(409, { message: `docklayout-layouts.json does not match ${sha}` });
  }
  files["docklayout-layouts.json"] = { mode: "100644", content };
  github.history.push(content);
  save(github);
  if (step.answerLost) process.exit(1);
  respond(current ? 200 : 201, { content: { sha: blobHash(Buffer.from(content, "base64")) } });
}
respond(404, { message: "Not Found" });

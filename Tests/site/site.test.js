// Opens the download page in headless Chrome and uses it: no packages, only Chrome's own
// debugging protocol. Skipped where there is no Chrome.
//
//   scripts/build-site.sh && node --test Tests/site/site.test.js
//   CHROME=<path>        which Chrome to run
//   SCREENSHOTS=<dir>    also save a picture of each page and width
"use strict";

const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const http = require("node:http");
const os = require("node:os");
const path = require("node:path");
const { after, before, test } = require("node:test");

const site = path.join(__dirname, "..", "..", "dist", "site");
const chrome = [
  process.env.CHROME,
  "/usr/bin/google-chrome",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
].find((file) => file && fs.existsSync(file));
const options = { skip: !chrome && "no Chrome here" };
const types = { ".html": "text/html", ".css": "text/css", ".js": "text/javascript", ".svg": "image/svg+xml", ".png": "image/png", ".woff2": "font/woff2" };

let server, browser, profile, socket, origin;
let id = 0;
const waiting = new Map();
const problems = [];

/** Sends one protocol command to the page. */
function send(method, params = {}) {
  return new Promise((resolve, reject) => {
    waiting.set(++id, { resolve, reject });
    socket.send(JSON.stringify({ id, method, params }));
  });
}

/** Runs an expression in the page and returns its value. */
async function run(expression) {
  const { result, exceptionDetails } = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
  assert.equal(exceptionDetails, undefined, exceptionDetails?.exception?.description);
  return result.value;
}

async function until(expression) {
  for (let i = 0; i < 100; i++) {
    if (await run(expression)) return;
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  assert.fail(`never true: ${expression}`);
}

const mouse = (type, { x, y }) => send("Input.dispatchMouseEvent", { type, x, y, button: "left", buttons: type === "mouseReleased" ? 0 : 1, clickCount: 1 });
const center = (selector) => run(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); e.scrollIntoView({ block: "center", behavior: "instant" }); const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
async function click(selector) {
  const at = await center(selector);
  await mouse("mousePressed", at);
  await mouse("mouseReleased", at);
}

async function open(page, width) {
  problems.length = 0;
  await send("Emulation.setDeviceMetricsOverride", { width, height: 900, deviceScaleFactor: 1, mobile: width < 600 });
  await send("Page.navigate", { url: origin + page });
  await until(`location.href === ${JSON.stringify(origin + page)} && document.readyState === "complete" && document.querySelectorAll("#dock li").length > 0`);
  await run("document.fonts.ready.then(() => true)");
}

before(async () => {
  if (!chrome) return;
  server = http.createServer((request, response) => {
    const file = path.join(site, decodeURIComponent(new URL(request.url, "http://x").pathname).replace(/\/$/, "/index.html"));
    if (!file.startsWith(site) || !fs.existsSync(file)) return response.writeHead(404).end();
    response.writeHead(200, { "Content-Type": types[path.extname(file)] }).end(fs.readFileSync(file));
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  origin = `http://127.0.0.1:${server.address().port}`;

  profile = fs.mkdtempSync(path.join(os.tmpdir(), "site-"));
  browser = spawn(chrome, ["--headless=new", "--no-first-run", "--disable-gpu", "--hide-scrollbars", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
  const port = await new Promise((resolve, reject) => {
    let log = "";
    browser.stderr.on("data", (data) => {
      log += data;
      const match = log.match(/listening on ws:\/\/[^:]+:(\d+)/);
      if (match) resolve(match[1]);
    });
    browser.on("exit", () => reject(new Error(`Chrome ended: ${log}`)));
  });
  const pages = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  socket = new WebSocket(pages.find((page) => page.type === "page").webSocketDebuggerUrl);
  await new Promise((resolve) => socket.addEventListener("open", resolve));
  socket.addEventListener("message", ({ data }) => {
    const message = JSON.parse(data);
    if (message.id) {
      const { resolve, reject } = waiting.get(message.id);
      waiting.delete(message.id);
      return message.error ? reject(new Error(message.error.message)) : resolve(message.result);
    }
    if (message.method === "Runtime.exceptionThrown") problems.push(message.params.exceptionDetails.exception?.description);
    if (message.method === "Network.responseReceived" && message.params.response.status >= 400) problems.push(message.params.response.url);
    if (message.method === "Network.requestWillBeSent" && !message.params.request.url.startsWith(origin)) problems.push(`asks another server: ${message.params.request.url}`);
  });
  for (const domain of ["Page", "Runtime", "Network"]) await send(`${domain}.enable`);
});

after(() => {
  socket?.close();
  browser?.removeAllListeners("exit").kill();
  server?.close();
});

for (const page of ["/", "/ja/"]) {
  for (const width of [360, 700, 1280]) {
    test(`${page} fits ${width} px`, options, async () => {
      await open(page, width);
      const found = await run(`(() => {
        const wide = [...document.querySelectorAll("body *")].filter((e) => !e.closest(".pool svg, .shell, #said") && e.getClientRects().length)
          .filter((e) => { const r = e.getBoundingClientRect(); return r.width && (r.left < -1 || r.right > innerWidth + 1); }).map((e) => e.tagName + "." + e.className);
        // Text that is cut off or wider than its own box.
        const cut = [...document.querySelectorAll("h1, h2, h3, p, li, a, button, summary, code")].filter((e) => e.id !== "said" && e.clientWidth && e.scrollWidth > e.clientWidth + 1).map((e) => e.textContent.slice(0, 40));
        const box = (s) => { const r = document.querySelector(s).getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom]; };
        const meet = (a, b) => a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3];
        const dock = box(".dock"), pool = box(".pool");
        return {
          wide, cut, scroll: document.documentElement.scrollWidth > innerWidth,
          menuOverText: meet(box("#menu"), box("h1")) || meet(box("#menu"), box(".get")),
          dockInPool: dock[1] > pool[1] && dock[3] < pool[3],
          tile: document.querySelector("#dock svg").getBoundingClientRect().width,
          strip: [...document.querySelectorAll("#strip svg")].every((e) => e.getBoundingClientRect().width > 20),
          duck: document.querySelector(".duck").naturalWidth > 0,
          font: document.fonts.check('20px "Lilita One"'),
        };
      })()`);
      if (process.env.SCREENSHOTS) {
        fs.mkdirSync(process.env.SCREENSHOTS, { recursive: true });
        const { data } = await send("Page.captureScreenshot", { captureBeyondViewport: true });
        fs.writeFileSync(path.join(process.env.SCREENSHOTS, `${page === "/" ? "en" : "ja"}-${width}.png`), Buffer.from(data, "base64"));
      }
      assert.ok(found.tile >= 24, `tiles are ${found.tile} px`);
      delete found.tile;
      assert.deepEqual(found, { wide: [], cut: [], scroll: false, menuOverText: false, dockInPool: true, strip: true, duck: true, font: true });
      assert.deepEqual(problems, []);
    });
  }

  test(`${page} the Dock switches, undoes, rearranges and saves`, options, async () => {
    await open(page, 1280);
    const checked = `document.querySelector('#rows [aria-checked="true"]')?.textContent`;
    const tiles = `document.querySelectorAll("#dock li[data-at]").length`;
    assert.equal(await run(checked), "Work");
    assert.equal(await run(`document.querySelector("#undo").disabled`), true);

    await click('#rows [data-layout="0"]');
    await until(`${tiles} === 2 && !document.querySelector(".raft.under")`);
    assert.equal(await run(checked), "Focus");
    await click("#undo");
    await until(`${tiles} === 7`);
    assert.equal(await run(checked), "Work");
    await until(`document.querySelector(".raft").getAnimations().length === 0`);

    // Drag the first tile past the second one.
    const from = await center("#dock li:nth-child(1)");
    const to = await center("#dock li:nth-child(2)");
    await mouse("mousePressed", from);
    await mouse("mouseMoved", { x: to.x + 8, y: to.y });
    await mouse("mouseReleased", { x: to.x + 8, y: to.y });
    assert.equal(await run(checked), undefined, "a rearranged Dock matches no layout");

    await click("#save");
    await send("Input.insertText", { text: "two words" });
    await click("#naming button");
    assert.equal(await run(`document.querySelectorAll("#rows button").length`), 3, "a bad name is not saved");
    await run(`document.querySelector("#layout-name").value = ""`);
    await click("#layout-name");
    await send("Input.insertText", { text: "Mine" });
    await click("#naming button");
    assert.equal(await run(checked), "Mine");
    assert.deepEqual(problems, []);
  });
}

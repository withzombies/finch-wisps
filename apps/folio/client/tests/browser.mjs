// Drive two real browser tabs against a real server. Needs Chrome and a built
// folio binary and client. Run from the workspace root:
//   node apps/folio/client/tests/browser.mjs
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";

const chromePath = process.env.CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const work = mkdtempSync(join(tmpdir(), "folio-"));
const port = 20000 + Math.floor(Math.random() * 20000);
const base = `http://127.0.0.1:${port}`;
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const until = async (what, check, ms = 10000) => {
  const end = Date.now() + ms;
  for (;;) {
    const value = await Promise.resolve().then(check).catch(() => false);
    if (value) return value;
    if (Date.now() > end) throw new Error(`timed out waiting for ${what}`);
    await sleep(25);
  }
};

let server;
const start = async () => {
  server = spawn("target/debug/folio", ["--listen", `127.0.0.1:${port}`, "--database", join(work, "db.sqlite")], { stdio: ["ignore", "inherit", "inherit"] });
  await until("the server", async () => (await fetch(`${base}/d/test`)).ok);
};
const stop = (signal) => new Promise((done) => { server.once("exit", (code) => done(code)); server.kill(signal); });

const chrome = spawn(chromePath, ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${join(work, "chrome")}`, "--no-first-run", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
const endpoint = await new Promise((done, fail) => {
  let log = "";
  chrome.stderr.on("data", (data) => { log += data; const found = log.match(/ws:\/\/\S+/); if (found) done(found[0]); });
  chrome.once("exit", () => fail(new Error("Chrome did not start: " + log)));
});
const wire = new WebSocket(endpoint);
await new Promise((done) => { wire.onopen = done; });
let calls = 0;
const waiting = new Map();
const problems = [];
wire.onmessage = ({ data }) => {
  const message = JSON.parse(data);
  if (message.method === "Runtime.exceptionThrown") problems.push(message.params.exceptionDetails.exception?.description);
  if (message.id) { const { done, fail } = waiting.get(message.id); waiting.delete(message.id); message.error ? fail(new Error(message.error.message)) : done(message.result); }
};
const call = (method, params = {}, sessionId) => new Promise((done, fail) => {
  waiting.set(++calls, { done, fail });
  wire.send(JSON.stringify({ id: calls, method, params, sessionId }));
});
const tab = async (path) => {
  const { browserContextId } = await call("Target.createBrowserContext");
  const { targetId } = await call("Target.createTarget", { url: base + path, browserContextId });
  const { sessionId } = await call("Target.attachToTarget", { targetId, flatten: true });
  await call("Runtime.enable", {}, sessionId);
  const run = async (expression) => {
    const { result, exceptionDetails } = await call("Runtime.evaluate", { expression, returnByValue: true }, sessionId);
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description);
    return result.value;
  };
  const page = {
    run,
    text: () => run(`document.querySelector("textarea").value`),
    caret: (at) => run(`{ const a = document.querySelector("textarea"); a.focus(); a.setSelectionRange(${at}, ${at}); }`),
    where: () => run(`document.querySelector("textarea").selectionStart`),
    type: (text) => call("Input.insertText", { text }, sessionId),
    status: () => run(`document.querySelector("[role=status]").textContent`),
    shot: async () => (await call("Page.captureScreenshot", {}, sessionId)).data,
  };
  await until("a live editor", () => run(`document.querySelector("textarea")?.disabled === false`), 5000)
    .catch(async (error) => { throw new Error(`${error.message}: ${await run("location.href + ' ' + document.body.innerHTML")} ${problems.join("\n")}`); });
  return page;
};
const both = (a, b, text) => until(JSON.stringify(text), async () => (await a.text()) === text && (await b.text()) === text)
  .catch(async (error) => { throw new Error(`${error.message}\n  a: ${JSON.stringify(await a.text())}\n  b: ${JSON.stringify(await b.text())}`); });

try {
  await start();
  const ada = await tab("/d/test");
  const lin = await tab("/d/test");

  await ada.caret(0);
  await ada.type("Hello world 🐦");
  await both(ada, lin, "Hello world 🐦");
  console.log("ok  an edit reaches the other window");

  await lin.caret(5);
  await ada.caret(0);
  await ada.type("Oh. ");
  await both(ada, lin, "Oh. Hello world 🐦");
  assert.equal(await lin.where(), 9);
  console.log("ok  the caret stays with its text");

  await ada.caret(0);
  await lin.caret((await lin.text()).length);
  for (let i = 0; i < 40; i++) await Promise.all([ada.type("a"), lin.type("z")]);
  await both(ada, lin, "a".repeat(40) + "Oh. Hello world 🐦" + "z".repeat(40));
  console.log("ok  40 simultaneous keystrokes from each side are all kept");

  await stop("SIGKILL");
  await until("offline status", async () => (await ada.status()).startsWith("Offline"));
  await ada.caret(0);
  await ada.type("[A]");
  await lin.caret(0);
  await lin.type("[L]");
  await start();
  await until("both to reconnect", async () => (await ada.status()) === "Connected" && (await lin.status()) === "Connected", 40000);
  await until("matching text", async () => (await ada.text()) === (await lin.text()));
  const merged = await ada.text();
  assert.ok(merged.startsWith("[A][L]a") || merged.startsWith("[L][A]a"), merged.slice(0, 20));
  assert.equal(await (await fetch(`${base}/d/test/text`)).text(), merged);
  console.log("ok  after killing the server, offline edits from both sides merge");

  const late = await tab("/d/test");
  assert.equal(await late.text(), merged);
  console.log("ok  a new visitor sees the saved document");
  if (process.env.SHOT) (await import("node:fs")).writeFileSync(process.env.SHOT, Buffer.from(await late.shot(), "base64"));

  const began = Date.now();
  assert.equal(await stop("SIGTERM"), 0);
  console.log(`ok  the server stops cleanly with editors connected (${Date.now() - began} ms)`);
  assert.deepEqual(problems, []);
} finally {
  if (server.exitCode === null && server.signalCode === null) server.kill("SIGKILL");
  chrome.kill();
  await sleep(300);
  rmSync(work, { recursive: true, force: true, maxRetries: 5 });
}
process.exit(0);

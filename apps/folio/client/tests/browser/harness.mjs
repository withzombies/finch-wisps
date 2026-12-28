// Runs a folio server on a random port with a temporary database, and headless
// Chrome over the DevTools protocol. No packages needed.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Page } from "./page.mjs";

const chromePath = process.env.CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
export const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
export const until = async (what, check, ms = 10000) => {
  const end = Date.now() + ms;
  let last;
  for (;;) {
    const value = await Promise.resolve().then(check).catch((error) => { last = error; return false; });
    if (value) return value;
    if (Date.now() > end) throw new Error(`timed out waiting for ${what}${last ? `: ${last.message}` : ""}`);
    await sleep(25);
  }
};

// What the pages of a failed scenario show, since the page often says what went wrong. One that
// does not answer must not hold up the report.
export const showing = async (world) => (await Promise.all((world.pages ?? []).map(async (page, index) => {
  const words = page.run(`location.pathname + " " + [...document.querySelectorAll(".upload, [role=status], [role=alert]")].map((each) => each.innerText).filter(Boolean).join(" | ") + "\\n" + document.body.innerText.slice(0, 600)`);
  return `--- page ${index}: ${await Promise.race([words, sleep(2000).then(() => "no answer")]).catch((error) => error.message)}`;
}))).join("\n");

// Asked of the system. With a port at random, now and then a scenario talked to
// some other program and could not sign in.
export const freePort = () => new Promise((done, fail) => {
  const probe = createServer().once("error", fail).listen(0, "127.0.0.1", () => { const { port } = probe.address(); probe.close(() => done(port)); });
});

// Thrown by a step that a browser gives tests no way to take.
export class Unsupported extends Error {}

export class World {
  // How many scenarios may run at once.
  static together = 4;

  static async start() {
    const world = new this();
    world.work = mkdtempSync(join(tmpdir(), "folio-"));
    world.port = await freePort();
    world.base = `http://127.0.0.1:${world.port}`;
    // Exceptions and console errors from any page, which no test expects.
    world.problems = [];
    world.pages = [];
    // Kinds of dialog that opened, such as "beforeunload". Each is accepted.
    world.dialogs = [];
    world.waiting = new Map();
    world.listeners = new Map();
    world.calls = 0;
    try {
      await world.serve();
      await world.browse();
    } catch (error) {
      await world.end();
      throw error;
    }
    return world;
  }

  async serve() {
    this.server = spawn("target/debug/folio", ["--listen", `127.0.0.1:${this.port}`, "--database", join(this.work, "db.sqlite"), ...(this.assets ? ["--assets", this.assets] : [])], { stdio: ["ignore", "ignore", "inherit"] });
    await until("the server", async () => (await fetch(`${this.base}/login`)).ok);
  }

  // Resolves with the exit code.
  halt(signal) {
    return new Promise((done) => { this.server.once("exit", done); this.server.kill(signal); });
  }

  // Now and then Chrome hangs before it has opened anything, so it gets a second chance.
  async browse() {
    const endpoint = await this.openChrome().catch((error) => { console.log(`        ${error.message}, so it is started again`); return this.openChrome(); });
    this.wire = new WebSocket(endpoint);
    await new Promise((done) => { this.wire.onopen = done; });
    this.wire.onmessage = ({ data }) => this.heard(JSON.parse(data));
  }

  // Resolves with the address of the browser's DevTools.
  async openChrome(ms = 30000) {
    const chrome = this.chrome = spawn(chromePath, ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${join(this.work, "chrome")}`, "--no-first-run", "--hide-scrollbars", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
    let limit;
    try {
      return await new Promise((done, fail) => {
        let log = "";
        chrome.stderr.on("data", (data) => { log += data; const found = log.match(/ws:\/\/\S+/); if (found) done(found[0]); });
        chrome.once("exit", () => fail(new Error("Chrome did not start: " + log)));
        limit = setTimeout(() => { chrome.kill("SIGKILL"); fail(new Error(`Chrome did not start within ${ms / 1000} seconds`)); }, ms);
      });
    } finally {
      clearTimeout(limit);
    }
  }

  heard({ id, method, params, sessionId, result, error }) {
    if (method === "Runtime.exceptionThrown") this.problems.push(params.exceptionDetails.exception?.description ?? params.exceptionDetails.text);
    if (method === "Runtime.consoleAPICalled" && params.type === "error") this.problems.push(params.args.map((each) => each.value ?? each.description).join(" "));
    if (method === "Page.javascriptDialogOpening") this.dialogs.push(params.type);
    if (method === "Page.javascriptDialogOpening") this.call("Page.handleJavaScriptDialog", { accept: true }, sessionId);
    if (!id) return;
    const { done, fail } = this.waiting.get(id);
    this.waiting.delete(id);
    if (error) fail(new Error(error.message)); else done(result);
  }

  call(method, params = {}, sessionId) {
    return new Promise((done, fail) => {
      this.waiting.set(++this.calls, { done, fail });
      this.wire.send(JSON.stringify({ id: this.calls, method, params, sessionId }));
    });
  }

  // The browser stops at once, as in a crash, and starts again. Only pages
  // opened without a person of their own find their data again.
  async crash() {
    const gone = new Promise((done) => this.chrome.once("exit", done));
    this.chrome.kill("SIGKILL");
    await gone;
    await this.browse();
  }

  // A browser profile of its own, so its own cookies.
  async person() { return (await this.call("Target.createBrowserContext")).browserContextId; }

  // `before` runs in the page ahead of its own scripts, and `base` is the
  // address of another server than the usual one.
  async open(path, browserContextId, { width = 1280, height = 860, dark = false, before, base = this.base } = {}) {
    const { targetId } = await this.call("Target.createTarget", { url: "about:blank", browserContextId, newWindow: true, width, height });
    const { sessionId } = await this.call("Target.attachToTarget", { targetId, flatten: true });
    const page = new Page(this, sessionId, targetId, base);
    this.pages?.push(page);
    page.person = browserContextId;
    await page.call("Runtime.enable");
    await page.call("Page.enable");
    await page.call("Emulation.setFocusEmulationEnabled", { enabled: true });
    if (before) await page.call("Page.addScriptToEvaluateOnNewDocument", { source: before });
    await page.look({ width, height, dark });
    await page.go(path);
    return page;
  }

  // Create an account through the form and arrive where it leads. Without a
  // `person` in the options they get a browser profile of their own.
  async signUp(name, display, path = "/", options = {}) {
    const page = await this.open(path, "person" in options ? options.person : await this.person(), options);
    await until("the sign-in form", () => page.run(`!!document.querySelector("#name")`));
    await page.click("New here");
    await page.fill("#name", name);
    await page.fill("#display", display);
    await page.fill("#password", "correct horse battery");
    await page.click("Create account");
    await until(`${name} to be signed in`, () => page.run(`!location.pathname.startsWith("/login")`));
    return page;
  }

  save(path, data) { writeFileSync(path, Buffer.from(data, "base64")); }

  async end() {
    if (this.server && this.server.exitCode === null && this.server.signalCode === null) this.server.kill("SIGKILL");
    this.chrome?.kill();
    await sleep(300);
    rmSync(this.work, { recursive: true, force: true, maxRetries: 5 });
  }
}

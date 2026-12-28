// The scenarios in Firefox, over WebDriver BiDi. It needs only Firefox itself.
// BiDi cannot drive an input method, so composing is done from inside the
// browser over Marionette, the older protocol Firefox also speaks.
import { spawn } from "node:child_process";
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { Unsupported, World } from "./harness.mjs";
import { Marionette } from "./marionette.mjs";
import { Page } from "./page.mjs";

const firefoxPath = process.env.FIREFOX ?? "/Applications/Firefox.app/Contents/MacOS/firefox";
const mac = process.platform === "darwin";
const keys = { Enter: "\uE007", Backspace: "\uE003", Delete: "\uE017", Tab: "\uE004", Escape: "\uE00C", ArrowLeft: "\uE012", ArrowUp: "\uE013", ArrowRight: "\uE014", ArrowDown: "\uE015", Home: "\uE011", End: "\uE010",
  Shift: "\uE008", Ctrl: "\uE009", Alt: "\uE00A", Meta: "\uE03D", Mod: mac ? "\uE03D" : "\uE009" };

const prefs = {
  "browser.shell.checkDefaultBrowser": false,
  "browser.startup.page": 0,
  "datareporting.policy.dataSubmissionEnabled": false,
  "toolkit.telemetry.reportingpolicy.firstRun": false,
  "app.update.enabled": false,
  // Automation switches these off, and they are what some scenarios are about.
  "dom.disable_beforeunload": false,
  "dom.require_user_interaction_for_beforeunload": false,
};

// BiDi describes values instead of sending them.
const plain = (value) => {
  switch (value?.type) {
    case "undefined": return undefined;
    case "null": return null;
    case "array": return value.value.map(plain);
    case "object": return Object.fromEntries(value.value.map(([key, each]) => [key, plain(each)]));
    default: return value?.value;
  }
};

class FirefoxPage extends Page {
  call(method) { throw new Unsupported(`${method} is only for Chrome`); }

  async run(expression) {
    const reply = await this.world.call("script.evaluate", { expression, target: { context: this.targetId }, awaitPromise: true, serializationOptions: { maxObjectDepth: null } });
    if (reply.type === "exception") throw new Error(reply.exceptionDetails.text);
    return plain(reply.result);
  }

  navigate(url) { return this.world.call("browsingContext.navigate", { context: this.targetId, url, wait: "none" }); }

  close() { return this.world.call("browsingContext.close", { context: this.targetId }); }

  look({ width = 1280, height = 860, dark = false }) {
    if (dark) throw new Unsupported("Firefox cannot be asked for dark colours");
    return this.world.call("browsingContext.setViewport", { context: this.targetId, viewport: { width, height }, devicePixelRatio: 2 });
  }

  async shot(path) { this.world.save(path, (await this.world.call("browsingContext.captureScreenshot", { context: this.targetId })).data); }

  // Only the window in front has the focus, so whatever needs it goes there
  // first, and steps for different windows take turns.
  inFront(step) {
    const turn = this.world.turn.then(async () => {
      if (this.world.front !== this) await this.world.call("browsingContext.activate", { context: this.targetId });
      this.world.front = this;
      return step();
    });
    this.world.turn = turn.catch(() => {});
    return turn;
  }

  act(id, type, actions) { return this.inFront(() => this.world.call("input.performActions", { context: this.targetId, actions: [{ type, id, actions }] })); }

  async select(...range) { await this.inFront(() => {}); await super.select(...range); }

  async fill(...field) { await this.inFront(() => {}); await super.fill(...field); }

  async paste(data) {
    await this.inFront(() => this.world.marionette.copy(data));
    await this.press("Mod+V");
  }


  strike(...values) { return this.act("keyboard", "key", [...values.map((value) => ({ type: "keyDown", value })), ...values.toReversed().map((value) => ({ type: "keyUp", value }))]); }

  async type(text) { for (const char of text) await this.strike(char === "\n" ? keys.Enter : char); }

  press(combination) { return this.strike(...combination.split("+").map((key) => keys[key] ?? key.toLowerCase())); }

  press_at({ x, y }) {
    return this.act("mouse", "pointer", [{ type: "pointerMove", x: Math.round(x), y: Math.round(y) }, { type: "pointerDown", button: 0 }, { type: "pointerUp", button: 0 }]);
  }

  // Settles a composition, or else types.
  async insert(text) {
    if (this.composing) { this.composing = false; return this.inFront(() => this.world.marionette.compose(text, true)); }
    return this.type(text);
  }

  async compose(text) {
    this.composing = text !== "";
    await this.inFront(() => this.world.marionette.compose(text, false));
  }
}

export class FirefoxWorld extends World {
  static together = 3;

  turn = Promise.resolve();

  async browse() {
    const profile = join(this.work, "firefox");
    mkdirSync(profile, { recursive: true });
    const wanted = { ...prefs, "marionette.port": 0 };
    writeFileSync(join(profile, "user.js"), Object.entries(wanted).map(([name, value]) => `user_pref(${JSON.stringify(name)}, ${JSON.stringify(value)});\n`).join(""));
    // After a crash it still names the port of the browser before.
    rmSync(join(profile, "MarionetteActivePort"), { force: true });
    this.chrome = spawn(firefoxPath, ["--headless", "--marionette", "--remote-allow-system-access", "--remote-debugging-port=0", "--profile", profile, "--no-remote"], { stdio: ["ignore", "ignore", "pipe"] });
    await new Promise((done, fail) => {
      let log = "";
      this.chrome.stderr.on("data", (data) => { log += data; const found = log.match(/WebDriver BiDi listening on ws:/); if (found) done(); });
      this.chrome.once("exit", () => fail(new Error("Firefox did not start: " + log)));
    });
    // One session serves both protocols, and Marionette has to begin it.
    this.marionette = new Marionette(profile);
    const session = await this.marionette.start({ webSocketUrl: true, unhandledPromptBehavior: { beforeUnload: "ignore", default: "ignore" } });
    this.wire = new WebSocket(session);
    await new Promise((done, fail) => { this.wire.onopen = done; this.wire.onerror = () => fail(new Error("Firefox refused the connection")); });
    this.wire.onmessage = ({ data }) => this.heard(JSON.parse(data));
    await this.call("session.subscribe", { events: ["log.entryAdded", "browsingContext.userPromptOpened"] });
  }

  heard({ type, id, method, params, result, error, message }) {
    // Firefox also reports every refused socket there, which some scenarios
    // cause.
    if (method === "log.entryAdded" && params.level === "error" && (params.type === "javascript" || params.method === "error") && !/^Firefox can’t establish a connection to/.test(params.text)) this.problems.push(params.text);
    if (method === "browsingContext.userPromptOpened") {
      this.dialogs.push(params.type);
      // Left to itself, Firefox accepts but never answers the navigation.
      this.call("browsingContext.handleUserPrompt", { context: params.context, accept: true }).catch(() => {});
    }
    if (!id) return;
    const { done, fail } = this.waiting.get(id);
    this.waiting.delete(id);
    if (type === "error") fail(new Error(`${error}: ${message}`)); else done(result);
  }

  call(method, params = {}) {
    return new Promise((done, fail) => {
      this.waiting.set(++this.calls, { done, fail });
      this.wire.send(JSON.stringify({ id: this.calls, method, params }));
    });
  }

  async person() { return (await this.call("browser.createUserContext")).userContext; }

  async open(path, userContext, { width = 1280, height = 860, dark = false, before, base } = {}) {
    const { context } = await this.call("browsingContext.create", { type: "window", userContext: userContext ?? "default" });
    const page = new FirefoxPage(this, null, context, base);
    page.person = userContext;
    this.front = page;
    if (before) await this.call("script.addPreloadScript", { functionDeclaration: `() => { ${before} }`, contexts: [context] });
    await page.look({ width, height, dark });
    await page.go(path);
    return page;
  }

  async end() {
    this.marionette?.close();
    await super.end();
  }
}

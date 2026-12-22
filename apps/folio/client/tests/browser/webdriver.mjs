// The classic WebDriver protocol, which is all that Safari speaks: one HTTP
// request a step. `Driver` is a session, and `DrivenPage` one of its windows.
import { spawn } from "node:child_process";
import { Unsupported, until } from "./harness.mjs";
import { Page } from "./page.mjs";

const mac = process.platform === "darwin";
const keys = { Enter: "\uE007", Backspace: "\uE003", Delete: "\uE017", Tab: "\uE004", Escape: "\uE00C", ArrowLeft: "\uE012", ArrowUp: "\uE013", ArrowRight: "\uE014", ArrowDown: "\uE015", Home: "\uE011", End: "\uE010",
  Shift: "\uE008", Ctrl: "\uE009", Alt: "\uE00A", Meta: "\uE03D", Mod: mac ? "\uE03D" : "\uE009" };

export class Driver {
  // `command` must accept --port, as safaridriver does.
  static async start(command, capabilities) {
    const driver = new Driver();
    const port = 40000 + Math.floor(Math.random() * 9000);
    driver.base = `http://127.0.0.1:${port}`;
    driver.process = spawn(command, ["--port", String(port)], { stdio: "ignore" });
    driver.process.on("error", (error) => { driver.failed = error; });
    // Steps for different windows take turns, since only one is current.
    driver.turn = Promise.resolve();
    try {
      await until("the driver", async () => { if (driver.failed) throw driver.failed; return (await driver.send("GET", "/status")).ready !== false; });
      const { sessionId } = await driver.send("POST", "/session", { capabilities: { alwaysMatch: capabilities } });
      driver.path = `/session/${sessionId}`;
      // The window it came with stays open, to return to when others close.
      driver.home = driver.current = await driver.step("GET", "/window");
      return driver;
    } catch (error) {
      driver.process.kill();
      throw error;
    }
  }

  async send(method, path, body) {
    const reply = await fetch(this.base + path, { method, body: method === "POST" ? JSON.stringify(body ?? {}) : undefined, headers: { "Content-Type": "application/json" }, signal: AbortSignal.timeout(40_000) })
      .catch((error) => { throw new Error(`the driver did not answer ${method} ${path}: ${error.message}`); });
    const { value } = await reply.json();
    if (value?.error) throw new Error(`${value.error}: ${value.message}`);
    return value;
  }

  step(method, path, body) { return this.send(method, this.path + path, body); }

  within(handle, work) {
    const turn = this.turn.then(async () => {
      if (this.current !== handle) await this.step("POST", "/window", { handle });
      this.current = handle;
      return work();
    });
    this.turn = turn.catch(() => {});
    return turn;
  }

  async end() {
    await this.step("DELETE", "").catch(() => {});
    this.process.kill();
  }
}

export class DrivenPage extends Page {
  // `targetId` is the handle of a window.
  static async open(world, driver, base) {
    const { handle } = await driver.within(driver.home, () => driver.step("POST", "/window/new", { type: "window" }));
    const page = new DrivenPage(world, null, handle, base);
    page.driver = driver;
    return page;
  }

  step(method, path, body) { return this.driver.within(this.targetId, () => this.driver.step(method, path, body)); }

  call(method) { throw new Unsupported(`${method} is only for Chrome`); }

  // Runs the text in the page as Chrome would, so it may be an expression or
  // statements, and waits for what it gives.
  async run(expression) {
    const answer = await this.step("POST", "/execute/async", {
      script: `const done = arguments[arguments.length - 1];
        (async () => { ${/^\s*\{/.test(expression) ? expression : `return (${expression.trim().replace(/;$/, "")});`} })()
          .then((value) => done({ value: value === undefined ? null : value }), (error) => done({ error: String(error && error.stack || error) }));`,
      args: [],
    });
    if (answer.error) throw new Error(answer.error);
    return answer.value;
  }

  navigate(url) { return this.step("POST", "/url", { url }); }

  close() {
    return this.driver.within(this.targetId, async () => { await this.driver.step("DELETE", "/window"); this.driver.current = null; });
  }

  async look({ width = 1280, height = 860, dark = false }) {
    if (dark) throw new Unsupported("this browser cannot be asked for dark colours");
    await this.step("POST", "/window/rect", { width, height });
  }

  async shot(path) { this.world.save(path, await this.step("GET", "/screenshot")); }

  // A window behind another app's never hears of keys and clicks, and the driver
  // does not say so. Choosing the window again brings it to the front.
  async act(id, type, actions) {
    await until("the browser's window to be in front (is another app taking the focus?)", async () => {
      if (await this.run("document.hasFocus()")) return true;
      await this.driver.within(this.targetId, () => this.driver.step("POST", "/window", { handle: this.targetId }));
      return this.run("document.hasFocus()");
    });
    return this.step("POST", "/actions", { actions: [{ type, id, actions }] });
  }

  strike(...values) { return this.act("keyboard", "key", [...values.map((value) => ({ type: "keyDown", value })), ...values.toReversed().map((value) => ({ type: "keyUp", value }))]); }

  async type(text) { for (const char of text) await this.strike(char === "\n" ? keys.Enter : char); }

  press(combination) { return this.strike(...combination.split("+").map((key) => keys[key] ?? key.toLowerCase())); }

  press_at({ x, y }) {
    return this.act("mouse", "pointer", [{ type: "pointerMove", duration: 0, x: Math.round(x), y: Math.round(y) }, { type: "pointerDown", button: 0 }, { type: "pointerUp", button: 0 }]);
  }

  insert(text) { return this.type(text); }

  async compose() { throw new Unsupported("WebDriver has no input method"); }
}

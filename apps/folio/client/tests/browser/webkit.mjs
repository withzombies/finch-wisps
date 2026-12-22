// The scenarios in WebKit, the engine of Safari, as built for Playwright. It
// is not Safari, but it finds what the engine does differently without changing
// a system setting. When the build is missing, get it with
//   npx playwright-core install webkit
import { Unsupported, World } from "./harness.mjs";
import { Page } from "./page.mjs";

const { webkit } = await import("playwright-core").catch(() => { throw new Error("run npm install in apps/folio/client first"); });

class WebKitPage extends Page {
  call(method) { throw new Unsupported(`${method} is only for Chrome`); }

  run(expression) { return this.targetId.evaluate(expression); }

  navigate(url) { return this.targetId.goto(url, { waitUntil: "commit" }); }

  // WebKit moves the focus to an "autofocus" field a moment after it appears.
  async go(path) {
    await super.go(path);
    await this.run(`new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done())))`);
  }

  close() { return this.targetId.close(); }

  async look({ width = 1280, height = 860, dark = false }) {
    await this.targetId.setViewportSize({ width, height });
    await this.targetId.emulateMedia({ colorScheme: dark ? "dark" : "light" });
  }

  shot(path) { return this.targetId.screenshot({ path }); }

  async type(text) {
    for (const char of text) await (char === "\n" ? this.press("Enter") : /[ -~]/.test(char) ? this.targetId.keyboard.type(char) : this.insert(char));
  }

  press(keys) {
    return this.targetId.keyboard.press(keys.split("+").map((key) => ({ Mod: "ControlOrMeta", Ctrl: "Control" }[key] ?? (/^\d$/.test(key) ? `Digit${key}` : key.length === 1 ? `Key${key.toUpperCase()}` : key))).join("+"));
  }

  press_at({ x, y }) { return this.targetId.mouse.click(x, y); }

  insert(text) { return this.targetId.keyboard.insertText(text); }

  async compose() { throw new Unsupported("WebKit gives tests no input method"); }
}

export class WebKitWorld extends World {
  static together = 3;

  async browse() {
    this.browser = await webkit.launch();
    this.everyone = await this.browser.newContext();
  }

  call(method) { throw new Unsupported(`${method} is only for Chrome`); }

  person() { return this.browser.newContext(); }

  async crash() { throw new Unsupported("WebKit cannot be stopped and started with the same data"); }

  async open(path, person, { width = 1280, height = 860, dark = false, before, base } = {}) {
    const tab = await (person ?? this.everyone).newPage();
    tab.on("pageerror", (error) => this.problems.push(error.stack ?? String(error)));
    // It also reports every failed connection there, which some scenarios cause.
    tab.on("console", (line) => { if (line.type() === "error" && !/^(Failed to load resource|WebSocket connection to)/.test(line.text())) this.problems.push(line.text()); });
    tab.on("dialog", (dialog) => { this.dialogs.push(dialog.type()); dialog.accept().catch(() => {}); });
    const page = new WebKitPage(this, null, tab, base);
    page.person = person;
    if (before) await tab.addInitScript(before);
    await page.look({ width, height, dark });
    await page.go(path);
    return page;
  }

  async end() {
    await this.browser?.close();
    await super.end();
  }
}

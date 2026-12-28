// One tab, driven the way a person would: by keys, clicks and what is on show.
import { until } from "./harness.mjs";

const mac = process.platform === "darwin";
const special = { Enter: 13, Backspace: 8, Delete: 46, Tab: 9, Escape: 27, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Home: 36, End: 35 };

export class Page {
  constructor(world, sessionId, targetId, base = world.base) { Object.assign(this, { world, sessionId, targetId, base }); }

  call(method, params) { return this.world.call(method, params, this.sessionId); }

  async run(expression) {
    const { result, exceptionDetails } = await this.call("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
    return result.value;
  }

  // The steps below, down to "The document", are all that differs in other
  // browsers. See firefox.mjs, webkit.mjs and safari.mjs.
  navigate(url) { return this.call("Page.navigate", { url }); }

  // Text as if from a keyboard, all at once.
  insert(text) { return this.call("Input.insertText", { text }); }

  // What an input method does while it is still choosing, and "" to give up.
  // `insert` then settles it.
  compose(text) { return this.call("Input.imeSetComposition", { text, selectionStart: text.length, selectionEnd: text.length }); }

  async go(path) {
    await this.navigate(this.base + path);
    await until("the page", () => this.run(`location.origin === ${JSON.stringify(this.base)} && document.readyState === "complete"`));
  }

  close() { return this.world.call("Target.closeTarget", { targetId: this.targetId }); }

  look({ width = 1280, height = 860, dark = false }) {
    return Promise.all([
      this.call("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 2, mobile: width < 600 }),
      this.call("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: dark ? "dark" : "light" }] }),
    ]);
  }

  async shot(path) { this.world.save(path, (await this.call("Page.captureScreenshot")).data); }

  // --- The document

  // One line per paragraph, as drawn.
  text() { return this.run(`[...document.querySelectorAll(".sheet:not(.preview) .text > :not(.list), .sheet:not(.preview) .text > .list > *")].map((each) => each.textContent).join("\\n")`); }

  html() { return this.run(`document.querySelector(".sheet:not(.preview) .text").innerHTML`); }

  status() { return this.run(`document.querySelector(".status").textContent`); }

  ready() { return until("a live document", async () => (await this.status()) === "Connected"); }

  // Select by position, or put the caret there. Counts scalars.
  async select(from, to = from) {
    await this.run(`(() => {
      const root = document.querySelector(".text");
      root.focus();
      // A range starts before its first character, not after the one before
      // it, which may be in another cell.
      const place = (position, inside) => {
        for (const paragraph of root.querySelectorAll(":scope > :not(.list), :scope > .list > *")) {
          const size = [...paragraph.textContent].length;
          if (position > size) { position -= size + 1; continue; }
          const walker = document.createTreeWalker(paragraph, NodeFilter.SHOW_TEXT);
          let end = [paragraph, 0];
          while (walker.nextNode()) {
            const chars = [...walker.currentNode.data];
            end = [walker.currentNode, walker.currentNode.data.length];
            if (position < chars.length || (!inside && position === chars.length)) return [walker.currentNode, chars.slice(0, position).join("").length];
            position -= chars.length;
          }
          return end;
        }
        throw new Error("no such position");
      };
      getSelection().setBaseAndExtent(...place(${from}, ${from !== to}), ...place(${to}));
    })()`);
    // The browser reports a new selection a moment later.
    await this.run(`new Promise((done) => setTimeout(done, 30))`);
  }

  async selectWords(words) {
    const text = await this.text();
    const at = text.indexOf(words);
    if (at < 0) throw new Error(`${JSON.stringify(words)} is not in ${JSON.stringify(text)}`);
    const from = [...text.slice(0, at)].length;
    await this.select(from, from + [...words].length);
  }

  // The caret's position, in scalars.
  caret() {
    return this.run(`(() => {
      const root = document.querySelector(".text");
      const { focusNode, focusOffset } = getSelection();
      let count = 0;
      for (const paragraph of root.querySelectorAll(":scope > :not(.list), :scope > .list > *")) {
        if (paragraph.contains(focusNode)) {
          const range = document.createRange();
          range.setStart(paragraph, 0);
          range.setEnd(focusNode, focusOffset);
          return count + [...range.toString()].length;
        }
        count += [...paragraph.textContent].length + 1;
      }
      return -1;
    })()`);
  }

  // --- Keys and clicks

  async type(text) {
    for (const char of text) {
      if (char === "\n") await this.press("Enter");
      else await this.call("Input.dispatchKeyEvent", { type: "keyDown", key: char, text: char, unmodifiedText: char }).then(() => this.call("Input.dispatchKeyEvent", { type: "keyUp", key: char }));
    }
  }

  // "Mod+Shift+Z", with Mod as the platform has it.
  async press(keys) {
    const parts = keys.split("+");
    const key = parts.pop();
    const modifiers = parts.reduce((sum, each) => sum | { Alt: 1, Ctrl: 2, Meta: 4, Shift: 8, Mod: mac ? 4 : 2 }[each], 0);
    const digit = /^\d$/.test(key);
    const code = special[key] ? key : digit ? `Digit${key}` : `Key${key.toUpperCase()}`;
    const windowsVirtualKeyCode = special[key] ?? key.toUpperCase().charCodeAt(0);
    const text = key === "Enter" ? "\r" : undefined;
    const commands = { Backspace: ["deleteBackward"], Delete: ["deleteForward"], ArrowLeft: ["moveLeft"], ArrowRight: ["moveRight"], Enter: ["insertNewline"] }[key];
    await this.call("Input.dispatchKeyEvent", { type: text ? "keyDown" : "rawKeyDown", key: special[key] || digit ? key : key.toLowerCase(), code, modifiers, windowsVirtualKeyCode, text, commands: keys === "Alt+Backspace" ? ["deleteWordBackward"] : modifiers ? undefined : commands });
    await this.call("Input.dispatchKeyEvent", { type: "keyUp", key, code, modifiers, windowsVirtualKeyCode });
  }

  // Click what a person would call `name`: its label or its words.
  async click(name) {
    const point = await until(`something called ${JSON.stringify(name)}`, () => this.run(`(() => {
      const wanted = ${JSON.stringify(name)};
      const scope = document.querySelector("dialog[open]") ?? document;
      const all = [...scope.querySelectorAll("button, a, summary, select")].filter((each) => each.getClientRects().length && !each.disabled);
      const words = (node) => [...node.childNodes].map((each) => each.nodeType === 3 ? each.data : each.getAttribute?.("aria-hidden") ? "" : words(each)).join("");
      const called = (each) => (each.getAttribute("aria-label") ?? words(each)).trim();
      const found = all.find((each) => called(each) === wanted) ?? all.find((each) => called(each).startsWith(wanted)) ?? all.find((each) => each.closest("div, form")?.textContent.startsWith(wanted));
      if (!found) return null;
      found.scrollIntoView({ block: "nearest", inline: "nearest" });
      const { left, top, width, height } = found.getBoundingClientRect();
      return { x: left + width / 2, y: top + height / 2 };
    })()`));
    await this.press_at(point);
  }

  async press_at({ x, y }) {
    for (const type of ["mouseMoved", "mousePressed", "mouseReleased"]) await this.call("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1 });
  }

  // A browser tells the page of a new caret a moment after the click. What comes next, such as a
  // menu for the cell or the picture, is about the old place if it does not wait for that.
  async clickOn(selector) {
    const point = await until(selector, () => this.run(`(() => { const box = document.querySelector(${JSON.stringify(selector)})?.getClientRects()[0]; return box && { x: box.left + box.width / 2, y: box.top + box.height / 2 }; })()`));
    const inText = await this.run(`(() => { globalThis.carets = 0; globalThis.countCaret ??= addEventListener("select-text", () => { globalThis.carets++; }, true) ?? true; return !!document.querySelector(${JSON.stringify(selector)})?.closest(".text"); })()`);
    await this.press_at(point);
    if (!inText) return;
    // There is no news if the caret was there already.
    await until("the caret", () => this.run(`globalThis.carets > 0`), 400).catch(() => {});
    await this.run(`new Promise((done) => setTimeout(done, 30))`);
  }

  // The menu "Table" offers rows and columns only if it knows, when it opens, that the caret is in a table.
  async openTableMenu() {
    await until("the caret in a table", () => this.run(`[...document.querySelectorAll(".toolbar button")].some((each) => each.getAttribute("aria-label") === "Table" && each.getAttribute("aria-pressed") === "true")`));
    await this.click("Table");
  }

  async fill(selector, text) {
    await until(selector, () => this.run(`(() => { const field = document.querySelector(${JSON.stringify(selector)}); if (!field) return false; field.focus(); field.select?.(); return document.activeElement === field; })()`));
    await this.insert(text);
  }

  async choose(selector, value) {
    await until(`the choice ${value}`, () => this.run(`!!document.querySelector(${JSON.stringify(selector)})`));
    return this.run(`(() => { const list = document.querySelector(${JSON.stringify(selector)}); list.value = ${JSON.stringify(value)}; list.dispatchEvent(new Event("change", { bubbles: true })); })()`);
  }

  // Everything on show, for asking whether some words are there.
  shows(words) { return this.run(`document.body.innerText.includes(${JSON.stringify(words)})`); }

  sees(words) { return until(`${JSON.stringify(words)} on the page`, () => this.shows(words)); }

  paste(data) {
    return this.run(`(() => { const data = new DataTransfer(); for (const [type, value] of Object.entries(${JSON.stringify(data)})) data.setData(type, value); document.querySelector(".text").dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true })); })()`);
  }
}

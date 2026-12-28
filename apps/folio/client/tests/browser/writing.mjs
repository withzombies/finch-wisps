// One person writing: keys, formatting, composition, the clipboard and undo.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { writer } from "./people.mjs";

const becomes = (page, text) => until(JSON.stringify(text), async () => (await page.text()) === text)
  .catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await page.text())}`); });

export const typingAndDeletingByKeys = async (world) => {
  const ada = await writer(world);
  await ada.type("Hi 👩🏽‍💻é\nthere");
  await becomes(ada, "Hi 👩🏽‍💻é\nthere");
  await ada.press("Backspace");
  await becomes(ada, "Hi 👩🏽‍💻é\nther");
  await ada.select(8);
  await ada.press("Backspace");
  await becomes(ada, "Hi 👩🏽‍💻\nther");
  await ada.press("Backspace");
  await becomes(ada, "Hi \nther");
  await ada.press("Delete");
  await becomes(ada, "Hi ther");
  assert.equal(await ada.caret(), 3);
  await ada.press("Alt+Backspace");
  await becomes(ada, "ther");
  await ada.select(0, (await ada.text()).length);
  await ada.type("x");
  await becomes(ada, "x");
};

export const theCaretWhenTheTextGetsTheFocus = async (world) => {
  const ada = await writer(world);
  await ada.type("one two");
  await ada.select(3);
  // From elsewhere on the page, it is where it was.
  await ada.run(`{ document.querySelector("#mode, button").focus(); document.querySelector(".text").focus(); }`);
  await until("the caret where it was", async () => (await ada.caret()) === 3);
  // The caret can have moved just before, so that the page has not heard of it: when the window
  // gets the focus, and when a choice in the toolbar gives it back to the text.
  for (const [n, focus] of [`root.dispatchEvent(new FocusEvent("focus"))`, `root.parentElement.focusText()`].entries()) {
    await ada.select(1);
    await ada.run(`{
      const root = document.querySelector(".text");
      getSelection().selectAllChildren(root.firstElementChild);
      getSelection().collapseToEnd();
      ${focus};
    }`);
    await ada.type("!");
    await becomes(ada, "one two" + "!".repeat(n + 1));
  }
};

export const headingsAndLists = async (world) => {
  const ada = await writer(world);
  await ada.type("Title");
  await ada.press("Mod+Alt+1");
  await ada.type("\nplain");
  await ada.press("Enter");
  await ada.press("Mod+Shift+8");
  await ada.type("one\ntwo");
  await ada.press("Tab");
  await ada.type("\n");
  await ada.type("\n\nend");
  const shape = () => ada.run(`[...document.querySelectorAll(".text > :not(.list), .text > .list > *")].map((each) => [each.localName, each.className, each.dataset.indent ?? "", each.textContent].join("|"))`);
  assert.deepEqual(await shape(), ["h1|||Title", "p|||plain", "p|bullet||one", "p|bullet|1|two", "p|||end"]);
};

// Neighbouring items share an element, which has to split and join with them.
export const listsSplitAndJoin = async (world) => {
  const ada = await writer(world);
  await ada.type("one");
  await ada.press("Mod+Shift+8");
  await ada.type("\ntwo\nthree\nfour");
  const lists = () => ada.run(`[...document.querySelectorAll(".text > *")].map((each) => each.className === "list" ? [...each.children].map((item) => item.textContent) : each.textContent)`);
  const settle = (wanted) => until(JSON.stringify(wanted), async () => JSON.stringify(await lists()) === JSON.stringify(wanted));
  await settle([["one", "two", "three", "four"]]);
  await ada.selectWords("two");
  await ada.press("Mod+Shift+8");
  await settle([["one"], "two", ["three", "four"]]);
  await ada.type("2");
  await ada.press("Mod+Shift+8");
  await settle([["one", "2", "three", "four"]]);
  await ada.select(3, 6);
  await ada.press("Backspace");
  await settle([["onethree", "four"]]);
  await ada.press("Mod+Z");
  await settle([["one", "2", "three", "four"]]);
};

export const inlineFormatting = async (world) => {
  const ada = await writer(world);
  await ada.type("plain ");
  await ada.press("Mod+B");
  await ada.type("bold");
  await ada.press("Mod+B");
  await ada.type(" after");
  assert.equal(await ada.html(), `<p dir="auto" class="">plain <strong>bold</strong> after</p>`);
  await ada.selectWords("after");
  await ada.click("Italic");
  await until("italic", async () => (await ada.html()).includes("<em>after</em>"));
  assert.equal(await ada.run(`document.querySelector("#tool-italic").getAttribute("aria-pressed")`), "true");
  await ada.click("Highlight");
  await ada.click("None");
  await ada.click("Text colour");
  await until("the other menu", () => ada.run(`!!document.querySelector("#swatch-color-none") && !document.querySelector("#swatch-highlight-none")`));
  await ada.click("Blue");
  await until("blue", async () => (await ada.html()).includes("color-blue"));
};

export const linksAreSafe = async (world) => {
  const ada = await writer(world);
  await ada.type("read this");
  await ada.selectWords("this");
  await ada.press("Mod+K");
  await ada.fill("#link-address", "javascript:alert(1)");
  await ada.press("Enter");
  await ada.sees("Enter a web address");
  await ada.fill("#link-address", "example.com/a?b=<c>");
  await ada.press("Enter");
  await until("a link", async () => (await ada.html()).includes(`href="https://example.com/a?b=%3Cc%3E"`));
  // The rest is what another client might send, past every check of ours.
  await ada.run(`(async () => {
    const socket = new WebSocket(location.href.replace("http", "ws") + "/socket");
    const welcome = await new Promise((done) => { socket.onopen = () => socket.send(JSON.stringify({ case: "hello", data: { identity: null, version: { seen: {} }, void: [] } })); socket.onmessage = ({ data }) => done(JSON.parse(data).data._0); });
    const { site } = welcome.identity;
    let counter = 1000000;
    const top = Math.max(...welcome.operations.map(({ change }) => (change.data.id?.counter ?? 0) + (change.data.text?.length ?? 0)));
    const mark = (seq, name, value) => ({ site, seq, change: { case: "mark", data: { id: { counter: top + seq, site }, from: welcome.operations.find((op) => op.change.case === "insert").change.data.id && { case: "before", data: { id: welcome.operations.find((op) => op.change.case === "insert").change.data.id } }, to: { case: "end" }, name, value } } });
    socket.send(JSON.stringify({ case: "edit", data: { operations: [mark(1, "link", "javascript:alert(document.cookie)"), mark(2, "color", "red;background:url(//evil.test)"), mark(3, "block", "script")] } }));
    await new Promise((done) => setTimeout(done, 300));
    socket.close();
  })()`);
  await until("the hostile link to arrive", async () => !(await ada.html()).includes("example.com"));
  assert.equal(await ada.html(), `<p dir="auto" class="">read this</p>`);
};

export const composingACharacter = async (world) => {
  const ada = await writer(world);
  await ada.type("ab");
  await ada.select(1);
  const compose = (text) => ada.compose(text);
  await compose("に");
  await compose("にほ");
  // Firefox composes in another process, so the page hears of it a little later.
  await becomes(ada, "aにほb");
  await ada.insert("日本");
  await becomes(ada, "a日本b");
  assert.equal(await ada.caret(), 3);
  await ada.type("!");
  await becomes(ada, "a日本!b");
  // Giving up leaves nothing behind.
  await compose("x");
  await compose("");
  await becomes(ada, "a日本!b");
  await ada.press("Mod+Z");
  await becomes(ada, "ab");
};

export const pastingKeepsOnlyWhatFolioKnows = async (world) => {
  const ada = await writer(world);
  await ada.paste({ "text/plain": "no", "text/html": `<meta charset=utf-8><style>p{color:red}</style><h2 onclick="alert(1)">Big</h2>
    <p>Some <b>bold</b>   and <a href="https://example.com/">good</a> <a href="javascript:alert(1)">bad</a><img src=x onerror="alert(1)"><script>alert(1)</script></p>
    <ul><li>one</li><li>two<ul><li>deep</li></ul></li></ul><b style="font-weight:normal"><p>last <i>line</i></p></b>` });
  await becomes(ada, "Big\nSome bold and good bad\none\ntwo\ndeep\nlast line");
  assert.equal(await ada.html(), [
    `<h2 dir="auto" class="">Big</h2>`,
    `<p dir="auto" class="">Some <strong>bold</strong> and <a href="https://example.com/" target="_blank" rel="noopener noreferrer nofollow" title="https://example.com/">good</a> bad</p>`,
    `<div class="list" role="list"><p dir="auto" class="bullet" role="listitem" aria-level="1">one</p>`, `<p dir="auto" class="bullet" role="listitem" aria-level="1">two</p>`,
    `<p dir="auto" class="bullet" role="listitem" data-indent="1" aria-level="2">deep</p></div>`,
    `<p dir="auto" class="">last <em>line</em></p>`].join(""));
  await ada.select(1);
  await ada.paste({ "text/plain": "1\r\n2" });
  await becomes(ada, "B1\n2ig\nSome bold and good bad\none\ntwo\ndeep\nlast line");
  await ada.press("Mod+Z");
  await ada.press("Mod+Z");
  await becomes(ada, "");
  await ada.press("Mod+Shift+Z");
  await until("paste redone", async () => (await ada.html()).includes(`data-indent="1" aria-level="2">deep</p>`));
  // WebKit says that the pasted <style> had no effect, as it should not.
  world.problems = world.problems.filter((each) => !each.startsWith("Refused to apply a stylesheet"));
};

export const typingInALongDocument = async (world) => {
  const ada = await writer(world);
  const line = "The quick brown fox jumps over the lazy dog, and then it does so again. ".repeat(7).trim();
  const html = Array.from({ length: 100 }, (_, index) => `<p>${line.replace("fox", "<b>fox</b>").replace("lazy", "<i>lazy</i>")} ${index}</p>`).join("");
  await ada.paste({ "text/html": html });
  const size = (await ada.text()).length;
  assert.ok(size > 50000, String(size));
  await ada.select(Math.floor(size / 2));
  // From the key going down to the page being laid out with the letter in it.
  await ada.run(`(() => {
    globalThis.times = [];
    const root = document.querySelector(".text");
    let began = 0;
    root.addEventListener("keydown", () => { began = performance.now(); }, true);
    root.addEventListener("beforeinput", () => queueMicrotask(() => { document.body.offsetHeight; times.push(performance.now() - began); }));
  })()`);
  for (let index = 0; index < 60; index++) { await ada.type("abcde "[index % 6]); await sleep(5); }
  const times = (await ada.run("times")).sort((a, b) => a - b);
  assert.equal(times.length, 60);
  console.log(`        ${size} characters: ${times[30].toFixed(1)} ms a keystroke at the median, ${times[57].toFixed(1)} ms at the 95th percentile`);
  assert.ok(times[57] < 50, "typing is too slow");
};

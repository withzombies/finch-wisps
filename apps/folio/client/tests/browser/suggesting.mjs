// Suggested edits: an editor and someone who may only comment.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { cell, give, looks as outlined, png } from "./files.mjs";
import { askFor, both, pair, same, versionNow } from "./people.mjs";

// The text with proposals marked, as in "a -cat-+dog+ sat".
const marked = (page) => page.run(`[...document.querySelectorAll(".sheet:not(.preview) .text > :not(.list), .sheet:not(.preview) .text > .list > *")].map((paragraph) => {
  const walk = (node) => {
    if (node.nodeType === 3) return node.data;
    const inside = [...node.childNodes].map(walk).join("");
    return node.localName === "ins" ? "+" + inside + "+" : node.localName === "del" ? "-" + inside + "-" : node.classList.contains("suggested-format") ? "*" + inside + "*" : inside;
  };
  return walk(paragraph) + (paragraph.classList.contains("break-insert") ? "+¶+" : "") + (paragraph.classList.contains("break-delete") ? "-¶-" : "");
}).join("\\n")`);

const looks = (page, wanted) => until(JSON.stringify(wanted), async () => (await marked(page)) === wanted)
  .catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await marked(page))}`); });

const bothLook = async (a, b, wanted) => { await looks(a, wanted); await looks(b, wanted); };

const cards = (page) => page.run(`[...document.querySelectorAll(".proposal")].map((card) => card.querySelector(".who").textContent + ": " + [...card.querySelectorAll(".proposed")].map((each) => each.querySelector("dt").textContent + " " + each.querySelector("dd").textContent).join(" "))`);

const mode = async (page, name) => {
  await until("the mode list", () => page.run(`!!document.querySelector("#mode")`));
  await page.choose("#mode", name);
};

// Hold back what a page sends until it calls `release`, as a slow network would.
const hold = (page) => page.run(`{
  const send = WebSocket.prototype.send;
  const held = [];
  WebSocket.prototype.send = function (text) { held.push([this, text]); };
  globalThis.release = () => { WebSocket.prototype.send = send; for (const [socket, text] of held) if (socket.readyState === 1) send.call(socket, text); };
}`);

export const aCommenterSuggestsAndAnEditorDecides = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await ada.type("The cat sat on the mat");
  await both(ada, lin, "The cat sat on the mat");
  await lin.selectWords("cat");
  await lin.type("dog");
  await bothLook(ada, lin, "The -cat-+dog+ sat on the mat");
  // By name and by shape, not only by colour.
  assert.equal(await ada.run(`document.querySelector("ins").title`), "Lin Clark suggested to add this");
  assert.notEqual(await ada.run(`getComputedStyle(document.querySelector("ins")).textDecorationLine`), "none");
  await lin.selectWords("mat");
  await lin.press("Mod+B");
  await bothLook(ada, lin, "The -cat-+dog+ sat on the *mat*");
  await lin.selectWords(" on the ");
  await lin.press("Backspace");
  await bothLook(ada, lin, "The -cat-+dog+ sat- on the -*mat*");
  await ada.clickOn("ins");
  await ada.sees("3 suggestions");
  assert.deepEqual(await cards(ada), ["Lin Clark: Replace cat with dog", "Lin Clark: Delete  on the ", "Lin Clark: Format bold"]);
  // Talk about one, then settle them.
  await lin.click("Comments");
  await lin.sees("3 suggestions");
  assert.ok(!(await lin.shows("Accept")));
  await ada.fill(".proposal textarea", "Why a dog?");
  await ada.press("Mod+Enter");
  await lin.sees("Why a dog?");
  await lin.fill(".proposal textarea", "<b>They bark</b>");
  await lin.press("Mod+Enter");
  await ada.sees("<b>They bark</b>");
  await ada.click("Accept");
  await bothLook(ada, lin, "The dog sat- on the -*mat*");
  await ada.click("Reject");
  await bothLook(ada, lin, "The dog sat on the *mat*");
  await lin.click("Withdraw");
  await bothLook(ada, lin, "The dog sat on the mat");
  await ada.click("Activity");
  for (const words of ["Lin Clark suggested a change", "Ada Lovelace accepted a suggestion", "Ada Lovelace rejected a suggestion", "Lin Clark withdrew a suggestion"]) await ada.sees(words);
  assert.equal(await same(ada, lin), "The dog sat on the mat");
};

export const anEditorSuggestsAndPreviews = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("one two\nthree");
  await both(ada, lin, "one two\nthree");
  await mode(lin, "Suggesting");
  await lin.select(3);
  // Backspace and Delete step over what is already proposed for removal.
  await lin.press("Backspace");
  await lin.press("Backspace");
  await looks(lin, "o-ne- two\nthree");
  assert.equal(await lin.caret(), 1);
  await lin.press("Delete");
  await lin.press("Delete");
  await looks(lin, "o-ne t-wo\nthree");
  assert.equal(await lin.caret(), 5);
  await lin.select(7);
  await lin.press("Enter");
  await lin.type("new");
  await looks(lin, "o-ne t-wo+¶+\n+new+\nthree");
  await lin.press("Delete");
  await bothLook(ada, lin, "o-ne t-wo+¶+\n+new+-¶-\nthree");
  await mode(ada, "Preview: all accepted");
  await until("the preview", async () => (await ada.run(`[...document.querySelectorAll(".preview .text > :not(.list), .preview .text > .list > *")].map((each) => each.textContent).join("|")`)) === "owo|newthree");
  await ada.sees("Nothing has been accepted");
  await ada.click("Back");
  await mode(ada, "Preview: none accepted");
  await until("the other preview", async () => (await ada.run(`[...document.querySelectorAll(".preview .text > :not(.list), .preview .text > .list > *")].map((each) => each.textContent).join("|")`)) === "one two|three");
  await ada.click("Back");
  await ada.click("Comments");
  await ada.click("Accept all");
  await bothLook(ada, lin, "owo\nnewthree");
  await ada.click("Undo");
  await bothLook(ada, lin, "o-ne t-wo+¶+\n+new+-¶-\nthree");
  await ada.click("Reject all");
  await bothLook(ada, lin, "one two\nthree");
  // Undo takes back suggesting, too.
  await lin.select(3);
  await lin.type("!!");
  await bothLook(ada, lin, "one+!!+ two\nthree");
  await lin.press("Mod+Z");
  await bothLook(ada, lin, "one two\nthree");
  await lin.press("Mod+Shift+Z");
  await bothLook(ada, lin, "one+!!+ two\nthree");
  await same(ada, lin);
};

export const acceptingCrossesWithAChange = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await ada.type("start end");
  await both(ada, lin, "start end");
  await lin.select(5);
  await lin.type(" middle");
  await bothLook(ada, lin, "start+ middle+ end");
  await hold(lin);
  await lin.type("st");
  await looks(lin, "start+ middlest+ end");
  await ada.click("Comments");
  await ada.click("Accept");
  await looks(ada, "start middle end");
  await looks(lin, "start middle+st+ end");
  await lin.run(`release()`);
  await bothLook(ada, lin, "start middle+st+ end");
  // Taking back what was accepted a moment ago comes too late.
  await hold(lin);
  await lin.press("Backspace");
  await looks(lin, "start middle+s+ end");
  await ada.click("Accept");
  await looks(ada, "start middlest end");
  await lin.run(`release()`);
  await lin.sees("had just been accepted or changed");
  await until("a new connection", async () => (await lin.status()) === "Connected", 20000);
  await bothLook(ada, lin, "start middlest end");
  await lin.select(0);
  await lin.type("a ");
  await bothLook(ada, lin, "+a +start middlest end");
};

export const aLyingCommenterIsRefused = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await ada.type("safe");
  await both(ada, lin, "safe");
  const attempt = (changes) => lin.run(`new Promise((done) => {
    const socket = new WebSocket(location.href.replace("http", "ws") + "/socket");
    socket.onopen = () => socket.send(JSON.stringify({ case: "hello", data: { identity: null, version: { seen: {} }, void: [] } }));
    socket.onclose = ({ code, reason }) => done(code + " " + reason);
    socket.onmessage = ({ data }) => {
      const message = JSON.parse(data);
      if (message.case === "welcome") {
        const { identity: { site }, operations } = message.data._0;
        const first = operations.find(({ change }) => change.case === "insert").change.data.id;
        const next = 1 + Math.max(...operations.map(({ change }) => (change.data.id?.counter ?? 0) + [...(change.data.text ?? "x")].length - 1));
        const id = (offset) => ({ counter: next + offset, site });
        const mark = (at, name, from, to, value = "1") => ({ case: "mark", data: { id: id(at), from: { case: "before", data: { id: from } }, to: { case: "after", data: { id: to } }, name, value } });
        const changes = (${changes})({ id, first, site, mark });
        socket.send(JSON.stringify({ case: "edit", data: { operations: changes.map((change, index) => ({ site, seq: index + 1, change })) } }));
        setTimeout(() => done("accepted"), 700);
      }
    };
  })`);
  const refused = "4409 you may not make that change";
  assert.equal(await attempt(`({ id, first }) => [{ case: "insert", data: { id: id(0), after: first, text: "!" } }]`), refused);
  assert.equal(await attempt(`({ first }) => [{ case: "delete", data: { spans: [{ start: first, length: 1 }] } }]`), refused);
  assert.equal(await attempt(`({ id, first, site, mark }) => [{ case: "insert", data: { id: id(0), after: first, text: "!!" } }, mark(2, "suggest-insert:" + site + "-1", id(0), id(0))]`), refused);
  assert.equal(await attempt(`({ id, first, site, mark }) => [{ case: "insert", data: { id: id(0), after: first, text: "!!" } }, mark(2, "suggest-insert:" + site + "-1", id(0), id(1)), mark(3, "suggest-insert:" + site + "-1", id(0), id(1), null)]`), refused);
  assert.equal(await ada.text(), "safe");
  // The honest shape of the same thing.
  assert.equal(await attempt(`({ id, first, site, mark }) => [{ case: "insert", data: { id: id(0), after: first, text: "!!" } }, mark(2, "suggest-insert:" + site + "-1", id(0), id(1))]`), "accepted");
  await looks(ada, "s+!!+afe");
  world.problems.length = 0;
};

export const versionsKeepProposalsApart = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await ada.type("first words");
  await both(ada, lin, "first words");
  await lin.selectWords("words");
  await lin.type("text");
  await bothLook(ada, lin, "first -words-+text+");
  const first = await versionNow(ada);
  await ada.select(0, 5);
  await ada.type("last");
  await bothLook(ada, lin, "last -words-+text+");
  await askFor(ada, first);
  await ada.click("Version history");
  await until("a revision", () => ada.run(`!!document.querySelector(".revision")`));
  await ada.clickOn(".revision");
  await until("the preview", () => ada.run(`document.querySelector(".preview .text")?.textContent === "first wordstext"`));
  assert.deepEqual(await ada.run(`[document.querySelector(".preview ins").textContent, document.querySelector(".preview del").textContent]`), ["text", "words"]);
  // Only the accepted words go back. The suggestion is still open.
  await ada.click("Restore this version");
  await bothLook(ada, lin, "first -words-+text+");
  await sleep(100);
  await same(ada, lin);
};

export const composingASuggestion = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await ada.type("ab");
  await both(ada, lin, "ab");
  await lin.select(1);
  const compose = (text) => lin.call("Input.imeSetComposition", { text, selectionStart: text.length, selectionEnd: text.length });
  await compose("に");
  await compose("にほ");
  await lin.call("Input.insertText", { text: "日本" });
  await bothLook(ada, lin, "a+日本+b");
  await lin.type("!");
  await bothLook(ada, lin, "a+日本!+b");
  assert.equal(await lin.caret(), 4);
};

// How each cell of the table is drawn: + for proposed and - for one that should go.
const shape = (page) => page.run(`[...document.querySelectorAll(".sheet:not(.preview) .grid tr")].map((row) => [...row.children].map((each) => (each.classList.contains("proposed-insert") ? "+" : "") + (each.classList.contains("proposed-delete") ? "-" : "") + each.textContent).join("|")).join("/")`);
const shaped = (page, wanted) => until(wanted, async () => (await shape(page)) === wanted)
  .catch(async (error) => { throw new Error(`${error.message}, got ${await shape(page)}`); });

export const suggestingTablesAndPictures = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await ada.type("top");
  await ada.click("Table");
  await ada.fill("#table-rows", "2");
  await ada.fill("#table-columns", "2");
  await ada.press("Enter");
  await until("the table", () => ada.run(`!!document.querySelector(".grid") && document.activeElement.className.includes("text")`));
  await ada.type("a");
  await ada.press("Tab");
  await ada.type("b");
  await ada.press("Tab");
  await ada.type("c");
  await ada.press("Tab");
  await ada.type("d");
  await shaped(lin, "a|b/c|d");
  // A row from the menu, with words in it, and another by Tab at the end.
  await lin.clickOn(cell(1, 1));
  await lin.openTableMenu();
  await lin.click("Insert row below");
  await sleep(60);
  await lin.type("new");
  for (const page of [ada, lin]) await shaped(page, "a|b/+new|+/c|d");
  await ada.click("Comments");
  await ada.sees("1 suggestion");
  assert.deepEqual(await cards(ada), ["Lin Clark: Add a table row with new"]);
  assert.equal(await ada.run(`document.querySelector(".proposed-insert p").title`), "Lin Clark suggested to add this cell");
  await lin.clickOn(cell(3, 1));
  await lin.openTableMenu();
  await lin.click("Delete row");
  await sleep(60);
  for (const page of [ada, lin]) await shaped(page, "a|b/+new|+/-c|-d");
  assert.deepEqual((await cards(ada)).sort(), ["Lin Clark: Add a table row with new", "Lin Clark: Delete a table row including cd"]);
  // A preview has it both ways before anybody decides.
  await mode(ada, "Preview: all accepted");
  await outlined(ada, "top;#a|#b/new|;", ".preview");
  await ada.click("Back");
  await mode(ada, "Preview: none accepted");
  await outlined(ada, "top;#a|#b/c|d;", ".preview");
  await ada.click("Back");
  if (!(await ada.shows("Accept all"))) await ada.click("Comments");
  await ada.click("Accept all");
  for (const page of [ada, lin]) await outlined(page, "top;#a|#b/new|;");
  await ada.run(`document.querySelector(".text").focus()`);
  await ada.press("Mod+Z");
  for (const page of [ada, lin]) await shaped(page, "a|b/+new|+/-c|-d");
  await ada.click("Reject all");
  for (const page of [ada, lin]) await outlined(page, "top;#a|#b/c|d;");
  // A picture, and then how it is described.
  await lin.select(3);
  await give(lin, [png("a.png", 30, 20)]);
  for (const page of [ada, lin]) await outlined(page, "top[30];#a|#b/c|d;");
  await until("the picture", () => ada.run(`(() => { const picture = document.querySelector("ins .picture"); return picture?.complete && picture.naturalWidth === 30; })()`));
  assert.deepEqual(await cards(ada), ["Lin Clark: Add [picture]"]);
  await ada.click("Accept");
  await until("the decision", () => lin.run(`!document.querySelector("ins")`));
  await lin.clickOn(".picture");
  await lin.click("Picture");
  await lin.fill("#picture-alt", "A hill");
  await lin.fill("#picture-width", "50");
  await lin.press("Enter");
  for (const page of [ada, lin]) await outlined(page, "top[A hill 50];#a|#b/c|d;");
  await ada.click("Reject");
  for (const page of [ada, lin]) await outlined(page, "top[30];#a|#b/c|d;");
  await ada.select(0);
  await same(ada, lin);
  assert.equal(await ada.run(`!!document.querySelector(".text [title]")`), false);
};

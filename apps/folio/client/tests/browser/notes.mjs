// Footnotes: writing them, reading them, and what the page makes of odd ones.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { give, looks, outline, png } from "./files.mjs";
import { both, pair, same, writer } from "./people.mjs";

const numbers = (page) => page.run(`[...document.querySelectorAll(".text .note-mark")].map((each) => each.dataset.number).join()`);
const exported = (page, format) => page.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/export/${format}").then((reply) => reply.text())`);
const add = (page) => page.press("Mod+Alt+F");
// From the menu. It is drawn with the next frame, and so is what it did.
const choose = async (page, kind) => {
  await page.click("Footnote or endnote");
  await until("the menu", () => page.run(`!!document.querySelector("#note-foot")`));
  await page.click(kind);
  await until("the caret in the text", () => page.run(`!document.querySelector("#note-foot") && document.activeElement.className.includes("text")`));
};
const copied = (page) => page.run(`(() => { const data = new DataTransfer(); const event = new ClipboardEvent("copy", { bubbles: true, cancelable: true }); Object.defineProperty(event, "clipboardData", { value: data }); document.querySelector(".text").dispatchEvent(event); return { "text/plain": data.getData("text/plain"), "text/html": data.getData("text/html") }; })()`);

export const writingFootnotes = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("One two");
  await ada.select(3);
  await add(ada);
  await ada.type("First.");
  // Enter on an empty last line goes back to the text, right after the number.
  await ada.press("Enter");
  await ada.press("Enter");
  await ada.type("!");
  await both(ada, lin, "One! two\nFirst.");
  assert.equal(await numbers(lin), "1");
  // An earlier one takes its number.
  await ada.select(0);
  await choose(ada, "Footnote");
  await until("the second note", async () => (await numbers(ada)) === "1,2");
  await ada.type("Zeroth");
  await both(ada, lin, "One! two\nZeroth\nFirst.");
  assert.equal(await numbers(ada), "1,2");
  assert.equal(await ada.run(`[...document.querySelectorAll(".text .note")].map((each) => each.dataset.number).join()`), "1,2");
  // Lin writes in a note while Ada writes in the text before it.
  await lin.select(15);
  await ada.press("Enter");
  await ada.press("Enter");
  await Promise.all([lin.type(" is changed"), ada.type("Well. ")]);
  await both(ada, lin, "Well. One! two\nZeroth is changed\nFirst.");
  // The number leads to the note, and the note's number leads back.
  await ada.clickOn(".text .note-mark");
  await ada.type("?");
  await both(ada, lin, "Well. One! two\nZeroth is changed?\nFirst.");
  const { x, y } = await ada.run(`(() => { const { left, top, height } = document.querySelectorAll(".text .note")[1].getBoundingClientRect(); return { x: left + 12, y: top + height / 2 }; })()`);
  await ada.press_at({ x, y });
  await ada.type(",");
  await both(ada, lin, "Well. One,! two\nZeroth is changed?\nFirst.");
  await same(ada, lin);
};

export const deletingFootnotes = async (world) => {
  const ada = await writer(world);
  const shows = async (words, count) => {
    await until(JSON.stringify(words), async () => (await ada.text()) === words).catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await ada.text())}`); });
    assert.equal(await numbers(ada), count);
  };
  await ada.type("ab");
  await ada.select(1);
  await add(ada);
  await ada.type("xy");
  await shows("ab\nxy", "1");
  // The ends of a note hold.
  await ada.press("Delete");
  await ada.select(3);
  await ada.press("Backspace");
  await shows("ab\nxy", "1");
  // The number goes with all of its note, as one character.
  await ada.select(5);
  await ada.press("Enter");
  await ada.press("Enter");
  await ada.press("Backspace");
  await shows("ab", "");
  await ada.press("Mod+Z");
  await shows("ab\nxy", "1");
  await ada.press("Mod+Shift+Z");
  await shows("ab", "");
  await ada.press("Mod+Z");
  await shows("ab\nxy", "1");
  // An empty note goes too.
  await ada.select(5);
  await ada.press("Backspace");
  await ada.press("Backspace");
  await shows("ab\n", "1");
  await ada.press("Backspace");
  await shows("ab", "");
  await ada.type("c");
  await shows("acb", "");
  // Everything, first in a note and then in the text.
  await add(ada);
  await ada.type("note");
  await ada.press("Mod+A");
  await ada.type("n");
  await shows("acb\nn", "1");
  await ada.select(0);
  await ada.press("Mod+A");
  await ada.press("Mod+B");
  await until("bold in both", () => ada.run(`document.querySelectorAll(".text strong").length === 4 && !!document.querySelector(".text .note strong")`)).catch(async (error) => { throw new Error(`${error.message}, got ${await ada.html()}`); });
  await ada.press("Mod+A");
  await ada.type("z");
  await shows("z", "");
};

export const footnotesTravel = async (world) => {
  const ada = await writer(world);
  await ada.type("Claim end");
  await ada.select(5);
  await add(ada);
  await ada.type("See ");
  await give(ada, [png("a.png", 20, 10)]);
  await until("the picture", () => ada.run(`!!document.querySelector(".text .note img")`));
  await ada.select(0);
  await ada.press("Mod+A");
  const held = await copied(ada);
  assert.match(held["text/plain"], /^Claim \[See .*\] end$/);
  await ada.press("ArrowRight");
  await ada.select(9);
  await ada.press("Enter");
  await ada.paste(held);
  await until("two notes", async () => (await numbers(ada)) === "1,2");
  await until("the copy", async () => (await ada.text()) === "Claim end\nClaim end\nSee \nSee ").catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await ada.text())}`); });
  // In a note, a note becomes its words.
  await sleep(300);
  assert.match(await exported(ada, "markdown.txt").then(() => exported(ada, "text")), /^Claim\[1\] end\nClaim\[2\] end\n\n\[1\] See \[image\]\n\[2\] See \[image\]\n$/);
  // As other programs write them.
  await ada.press("Mod+A");
  await ada.paste({ "text/html": `<p>Word<a href="#_ftn1" name="_ftnref1"><span>[1]</span></a> and<sup><a href="#ftnt2" id="ftnt_ref2">[2]</a></sup> and<a href="#fn3" role="doc-noteref"><sup>3</sup></a>, <a href="https://x.test/#a">link</a></p><div><p id="x"><a href="#_ftnref1" name="_ftn1">[1]</a> from Word</p></div><div><p><a href="#ftnt_ref2" id="ftnt2">[2]</a> from Google</p></div><section role="doc-endnotes"><hr><ol><li id="fn3"><p>from</p><p>pandoc<a href="#fnref3" role="doc-backlink">back</a></p></li></ol></section>` });
  await looks(ada, "Word and and, link;from Word;from Google;frompandoc").catch(async (error) => { throw new Error(`${error.message}, got ${await outline(ada)}`); });
};

// Every format brings back what it was given.
export const footnotesComeBack = async (world) => {
  const ada = await writer(world);
  await ada.paste({ "text/html": `<p>One<span data-note>See <b>this</b> and <a href="https://x.test/">that</a>.</span> two.</p><table><tr><td>cell<span data-note>in a table</span></td><td>b</td></tr></table><ul><li>item<span data-note="end"><p>last * one</p><p>and <i>more</i></p></span></li></ul><p>end</p>` });
  const drawn = (page) => page.run(`document.querySelector(".sheet:not(.preview) .text").innerHTML`);
  await until("three notes", async () => (await numbers(ada)) === "1,2,i");
  await sleep(300);
  const [here, look] = [await drawn(ada), await outline(ada)];
  assert.equal(look, "One two.;cell|b;item;end;See this and that.;in a table;last * oneand more");
  for (const [format, name] of [["docx", "a.docx"], ["html", "a.html"], ["markdown", "a.md"]]) {
    const data = await ada.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/export/${format}").then(async (reply) => btoa(Array.from(new Uint8Array(await reply.arrayBuffer()), (each) => String.fromCharCode(each)).join("")))`);
    await ada.press("Mod+A");
    await ada.press("Backspace");
    await until("nothing", async () => (await ada.text()) === "");
    await give(ada, [{ name, type: "", data }]);
    await looks(ada, look);
    if (format === "docx") assert.equal(await drawn(ada), here);
    await ada.press("Mod+Z");
    await ada.press("Mod+Z");
    await until("the first again", async () => (await drawn(ada)) === here);
    await sleep(300);
  }
};

export const notesOfSeveralParagraphs = async (world) => {
  const { ada, lin } = await pair(world);
  const lines = (page) => page.run(`document.querySelector(".text .note")?.innerText.trimEnd()`);
  const both = (words) => until(JSON.stringify(words), async () => (await lines(ada)) === words && (await lines(lin)) === words).catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify([await lines(ada), await lines(lin)])}`); });
  await ada.type("ab");
  await ada.select(1);
  await add(ada);
  await ada.type("one\ntwo");
  await both("one\ntwo");
  // The caret is on the line that it looks to be on.
  await ada.press("Enter");
  await ada.type("three");
  await both("one\ntwo\nthree");
  for (let left = 6; left; left--) await ada.press("Backspace");
  await both("one\ntwo");
  await ada.type("!");
  await both("one\ntwo!");
  // Pasted paragraphs stay apart too.
  await ada.paste({ "text/html": "<p>x</p><h1>y</h1>" });
  await both("one\ntwo!x\ny");
  await ada.press("Mod+Z");
  await both("one\ntwo!");
  // Copied to the text they are paragraphs, and as a whole they are a note.
  await ada.press("Mod+A");
  assert.equal((await copied(ada))["text/plain"], "one\ntwo!");
  await ada.press("ArrowRight");
  await ada.press("Enter");
  await ada.press("Enter");
  await ada.type("-");
  await until("the text", async () => (await ada.text()).startsWith("a-b\n"));
  await sleep(300);
  assert.equal(await exported(ada, "text"), "a[1]-b\n\n[1] one\n    two!\n");
  await same(ada, lin);
};

export const endnotesBesideFootnotes = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("abc");
  await ada.select(1);
  await choose(ada, "Endnote");
  await until("the endnote", async () => (await numbers(ada)) === "i");
  await ada.type("later");
  // Over the number with the arrow keys, on either side of it.
  await ada.select(1);
  await ada.press("ArrowRight");
  await ada.type("R");
  await ada.press("ArrowLeft");
  await ada.press("ArrowLeft");
  await ada.type("L");
  await both(ada, lin, "aLRbc\nlater");
  assert.match(await ada.html(), /aL<sup[^>]*><\/sup>Rbc/);
  await ada.select(5);
  await add(ada);
  await ada.type("sooner");
  await both(ada, lin, "aLRbc\nsooner\nlater");
  assert.equal(await numbers(lin), "i,1");
  assert.deepEqual(await ada.run(`[...document.querySelectorAll(".text .notes")].map((each) => each.getAttribute("aria-label"))`), ["Footnotes", "Endnotes"]);
  await ada.press("Mod+Alt+" + (process.platform === "darwin" ? "E" : "D"));
  await until("another", async () => (await numbers(ada)) === "i,1,ii");
  await same(ada, lin);
};

export const suggestingFootnotes = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await ada.type("Some words");
  await until("the words", async () => (await lin.text()) === "Some words");
  await lin.select(4);
  await add(lin);
  await lin.type("why");
  await both(ada, lin, "Some words\nwhy");
  await ada.click("Comments");
  await until("the suggestion", () => ada.run(`document.body.innerText.includes("[why]")`));
  await sleep(300);
  assert.match(await exported(ada, "text"), /^Some words\n$/);
  await ada.click("Accept");
  await until("it accepted", async () => (await exported(ada, "text")).includes("Some[1] words\n\n[1] why"));
  assert.equal(await numbers(lin), "1");
};

// Another client may put marks anywhere. The page and the server must agree on
// what is a note, and the page must stay in step with the text. SEED repeats a run.
export const strangeNotes = async (world) => {
  const ada = await writer(world);
  await ada.type("abcdef");
  await sleep(200);
  const seed = Number(process.env.SEED ?? Date.now() % 100000);
  let state = seed;
  const pick = (count) => { state = (Math.imul(state, 1103515245) + 12345) & 0x7fffffff; return Math.floor((state / 2147483648) * count); };
  const parts = Array.from({ length: 400 }, () => (pick(2) ? { text: ["x", "yz", "\n", " w", "😀", "\u2028"][pick(6)] } : { text: "\ufffc", note: `${["a", "b"][pick(2)]}/${["open", "end", "close", "close"][pick(4)]}` }));
  await ada.run(`(async () => {
    const parts = ${JSON.stringify(parts)};
    const socket = new WebSocket(location.href.replace("http", "ws") + "/socket");
    const welcome = await new Promise((done) => { socket.onopen = () => socket.send(JSON.stringify({ case: "hello", data: { identity: null, version: { seen: {} }, void: [] } })); socket.onmessage = ({ data }) => done(JSON.parse(data).data._0); });
    const { site } = welcome.identity;
    const top = Math.max(...welcome.operations.map(({ change }) => (change.data.id?.counter ?? 0) + Math.max(0, (change.data.text?.length ?? 0) - 1)));
    const operations = [];
    const add = (change) => operations.push({ site, seq: operations.length + 1, change });
    const text = parts.map((part) => part.text).join("");
    add({ case: "insert", data: { id: { counter: top + 1, site }, after: null, text } });
    let at = top;
    let counter = top + [...text].length;
    for (const part of parts) {
      at += [...part.text].length;
      if (part.note) add({ case: "mark", data: { id: { counter: ++counter, site }, from: { case: "before", data: { id: { counter: at, site } } }, to: { case: "after", data: { id: { counter: at, site } } }, name: "note", value: part.note } });
    }
    socket.send(JSON.stringify({ case: "edit", data: { operations } }));
    await new Promise((done) => setTimeout(done, 500));
    socket.close();
  })()`);
  await until("the notes", async () => (await numbers(ada)) !== "");
  const text = await exported(ada, "html");
  const there = await ada.run(`(() => {
    const page = new DOMParser().parseFromString(${JSON.stringify(text)}, "text/html");
    for (const back of page.querySelectorAll("[role=doc-backlink]")) { back.previousSibling.data = back.previousSibling.data.replace(/ $/, ""); back.remove(); }
    return [...page.querySelectorAll("body > :not(section), section li")].map((each) => each.textContent).join("\\n");
  })()`);
  const here = await ada.run(`[...document.querySelectorAll(".text > :not(.list), .text > .list > *")].map((each) => { const copy = each.cloneNode(true); for (const mark of copy.querySelectorAll(".note-mark")) mark.append(mark.dataset.number); return copy.textContent; }).join("\\n")`);
  assert.equal(here, there, `seed ${seed}`);
  // Typing lands where the caret is, in the text and in a note.
  const before = await ada.text();
  const chars = [...before];
  for (const at of [pick(200), chars.length - 1 - pick(40)]) {
    await ada.select(at);
    await ada.type("Q");
    await until("the letter", async () => (await ada.text()).includes("Q"));
    const wanted = [...chars.slice(0, at), "Q", ...chars.slice(at)].join("");
    assert.equal(await ada.text(), wanted, `seed ${seed} at ${at}`);
    await ada.press("Backspace");
    await until("it gone", async () => (await ada.text()) === before);
  }
};

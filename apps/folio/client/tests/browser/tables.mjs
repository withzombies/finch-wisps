// Tables: made, written in, changed by two people at once, copied and undone.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { pair, same, writer } from "./people.mjs";
import { cell, looks, outline } from "./files.mjs";

const makeTable = async (page, rows, columns) => {
  await page.click("Table");
  await page.fill("#table-rows", String(rows));
  await page.fill("#table-columns", String(columns));
  await page.press("Enter");
  await until("a table", () => page.run(`!!document.querySelector(".grid")`));
  await sleep(60);
};
const choose = async (page, name) => { await page.openTableMenu(); await page.click(name); await sleep(60); };

export const tablesByKeyboard = async (world) => {
  const ada = await writer(world);
  await ada.type("top");
  await makeTable(ada, 2, 2);
  await ada.type("a");
  await ada.press("Tab");
  await ada.type("b");
  await ada.press("Tab");
  await ada.type("c");
  await ada.press("Tab");
  await ada.type("d\nmore");
  await looks(ada, "top;#a|#b/c|d+more;");
  // A row grows at the end, and Tab goes both ways.
  await ada.press("Tab");
  await ada.type("e");
  await ada.press("Shift+Tab");
  await ada.type("!");
  await looks(ada, "top;#a|#b/c|d+more!/e|;");
  assert.equal(await ada.run(`document.querySelector("folio-editor > .hidden").textContent`), "Row 2 of 3, column 2 of 2");
  // Backspace never leaves the cell, and Enter in a heading row stays in it.
  await ada.clickOn(cell(1, 2));
  await ada.press("Backspace");
  await ada.press("Backspace");
  await ada.press("Backspace");
  await looks(ada, "top;#a|#/c|d+more!/e|;");
  await choose(ada, "Insert column right");
  await ada.type("x");
  await choose(ada, "Insert row above");
  await looks(ada, "top;#|#|#/a||x/c|d+more!|/e||;");
  await choose(ada, "Header row");
  await choose(ada, "Delete column");
  await looks(ada, "top;|/a|/c|d+more!/e|;");
  await choose(ada, "Delete row");
  await ada.press("Mod+Z");
  await ada.press("Mod+Z");
  await looks(ada, "top;||/a||x/c|d+more!|/e||;");
  await ada.press("Mod+Shift+Z");
  await looks(ada, "top;|/a|/c|d+more!/e|;");
  // Escape lets go of Tab, so the keyboard is not caught in the text.
  await ada.clickOn(cell(2, 1));
  await ada.press("Escape");
  await ada.press("Tab");
  assert.equal(await ada.run(`document.querySelector(".text").contains(document.activeElement)`), false);
  await ada.clickOn(cell(2, 1));
  await choose(ada, "Delete table");
  await looks(ada, "top;");
  await ada.type("after");
  await looks(ada, "top;after");
  await ada.press("Mod+Z");
  await ada.press("Mod+Z");
  await looks(ada, "top;|/a|/c|d+more!/e|;");
};

const drag = async (page, from, to) => {
  const middle = (selector) => page.run(`(() => { const box = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return { x: box.left + 3, y: box.top + box.height / 2 }; })()`);
  const [a, b] = [await middle(from), await middle(to)];
  await page.call("Input.dispatchMouseEvent", { type: "mousePressed", ...a, button: "left", clickCount: 1 });
  await page.call("Input.dispatchMouseEvent", { type: "mouseMoved", x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, button: "left", buttons: 1 });
  await page.call("Input.dispatchMouseEvent", { type: "mouseMoved", ...b, button: "left", buttons: 1 });
  await page.call("Input.dispatchMouseEvent", { type: "mouseReleased", ...b, button: "left", clickCount: 1 });
  await sleep(60);
};

const web = `<table><thead><tr><th>Name</th><th colspan="2">Size</th></tr></thead><tbody><tr><td rowspan="2">Oak</td><td><b>20</b> m</td><td><script>alert(1)</script><p>tall</p><p>wide</p></td></tr><tr><td>3</td><td style="text-align:right">4</td></tr></tbody></table>`;

export const blocksOfCells = async (world) => {
  const ada = await writer(world);
  await ada.paste({ "text/html": `<p>before</p>${web}<p>after</p>` });
  await looks(ada, "before;#Name|#Size|#/Oak|20 m|tall+wide/|3|4;after");
  await drag(ada, cell(2, 2), cell(3, 3));
  assert.equal(await ada.run(`document.querySelectorAll(".picked").length`), 4);
  // What is copied comes back as a table, and as lines with tabs.
  const copied = await ada.run(`(() => { const data = new DataTransfer(); document.querySelector(".text").dispatchEvent(new ClipboardEvent("copy", { clipboardData: data, bubbles: true, cancelable: true })); return { text: data.getData("text/plain"), html: data.getData("text/html") }; })()`);
  assert.equal(copied.text, "20 m\ttall wide\n3\t4");
  await ada.press("Mod+B");
  await until("bold cells", () => ada.run(`document.querySelectorAll(".grid strong").length === 5`));
  await ada.press("Delete");
  await looks(ada, "before;#Name|#Size|#/Oak||/||;after");
  await ada.press("Mod+Z");
  await looks(ada, "before;#Name|#Size|#/Oak|20 m|tall+wide/|3|4;after");
  // Over cells it fills them, adding what is missing. Elsewhere it is new.
  await ada.clickOn(cell(3, 3));
  await ada.paste({ "text/html": copied.html });
  await looks(ada, "before;#Name|#Size|#|#/Oak|20 m|tall+wide|/|3|20 m|tall+wide/||3|4;after");
  await ada.press("Mod+Z");
  await looks(ada, "before;#Name|#Size|#/Oak|20 m|tall+wide/|3|4;after");
  await ada.select(3);
  await ada.paste({ "text/html": copied.html });
  await looks(ada, "bef;20 m|tall+wide/3|4;ore;#Name|#Size|#/Oak|20 m|tall+wide/|3|4;after");
  await ada.run(`getSelection().selectAllChildren(document.querySelector(".text"))`);
  await sleep(60);
  await ada.type("gone");
  await looks(ada, "gone");
  await ada.press("Mod+Z");
  await ada.press("Mod+Z");
  await looks(ada, "bef;20 m|tall+wide/3|4;ore;#Name|#Size|#/Oak|20 m|tall+wide/|3|4;after");
};

export const twoPeopleInATable = async (world) => {
  const { ada, lin } = await pair(world);
  await makeTable(ada, 2, 2);
  await looks(lin, "#|#/|;");
  await lin.clickOn(cell(2, 2));
  await ada.clickOn(cell(2, 1));
  // Lin's caret is shown to Ada inside the right cell.
  await until("a caret in the cell", () => ada.run(`(() => { const caret = document.querySelector(".caret")?.getBoundingClientRect(); const box = document.querySelector(${JSON.stringify(cell(2, 2))}).getBoundingClientRect(); return caret && caret.left >= box.left - 2 && caret.top >= box.top - 2 && caret.bottom <= box.bottom + 2; })()`));
  await Promise.all([lin.type("lin writes"), (async () => { await choose(ada, "Insert column left"); await choose(ada, "Insert row above"); })()]);
  await same(ada, lin);
  const { length } = (await outline(ada)).match(/lin writes/g) ?? [];
  assert.equal(length, 1);
  // One takes the row away while the other writes in it.
  await lin.run(`document.querySelector(".text").focus()`);
  const row = await lin.run(`[...document.querySelectorAll(".grid tr")].findIndex((each) => each.textContent.includes("lin")) + 1`);
  await ada.clickOn(cell(row, 2));
  await ada.openTableMenu();
  await Promise.all([lin.type(" on".repeat(40)), ada.click("Delete row")]);
  await sleep(200);
  await same(ada, lin);
  assert.match(await outline(ada), / on/);
  // Two rows added at one place are both there.
  const rows = await ada.run(`document.querySelectorAll(".grid tr").length`);
  await ada.clickOn(cell(1, 1));
  await lin.clickOn(cell(1, 1));
  await Promise.all([choose(ada, "Insert row below"), choose(lin, "Insert row below")]);
  await until("both rows", () => ada.run(`document.querySelectorAll(".grid tr").length === ${rows + 2}`));
  await same(ada, lin);
};

export const composingInACell = async (world) => {
  const ada = await writer(world);
  await makeTable(ada, 2, 2);
  await ada.clickOn(cell(2, 1));
  const compose = (text) => ada.call("Input.imeSetComposition", { text, selectionStart: text.length, selectionEnd: text.length });
  await compose("に");
  await compose("にほ");
  await ada.call("Input.insertText", { text: "日本" });
  await looks(ada, "#|#/日本|;");
  await ada.type("!");
  await looks(ada, "#|#/日本!|;");
  await ada.press("Tab");
  await ada.type("next");
  await looks(ada, "#|#/日本!|next;");
};

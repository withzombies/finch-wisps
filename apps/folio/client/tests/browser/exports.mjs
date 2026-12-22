// Documents as files, earlier versions, and marks no page of ours would send.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { askFor, versionNow, viewVersion, writer } from "./people.mjs";
import { cell, give, looks, outline, png } from "./files.mjs";

const exported = (page, format) => page.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/export/${format}").then(async (reply) => ({ status: reply.status, name: reply.headers.get("Content-Disposition"), text: await reply.text() }))`);

export const downloadingADocument = async (world) => {
  const ada = await writer(world);
  await ada.fill("#title", "Oak & ash");
  await ada.press("Enter");
  await ada.select(0);
  await ada.paste({ "text/html": `<h1>Trees</h1><ol><li>one<ul><li>deep</li></ul></li></ol><table><tr><th>Name</th><th>Size</th></tr><tr><td>Oak</td><td>20|m</td></tr></table><p><a href="https://x.test/">more</a> &lt;b&gt;</p>` });
  await give(ada, [png("a.png", 20, 10)]);
  await looks(ada, "Trees;one;deep;#Name|#Size/Oak|20|m;more <b>[20]");
  await sleep(200);
  const html = await exported(ada, "html");
  assert.match(html.name, /attachment; filename="Oak & ash.html"/);
  assert.match(html.text, /<h1 dir="auto">Trees<\/h1>/);
  assert.match(html.text, /&lt;b&gt;<img src="data:image\/png;base64,/);
  assert.match((await exported(ada, "text")).text, /Name\tSize\nOak\t20\|m\nmore <b>\[image\]/);
  assert.equal((await exported(ada, "docx")).status, 200);
  await ada.click("Download, print or import");
  await until("the menu", () => ada.run(`document.querySelector("#downloads").matches(":popover-open")`));
  assert.equal(await ada.run(`document.querySelectorAll("#downloads a[download]").length`), 4);
};

export const versionsWithTables = async (world) => {
  const ada = await writer(world);
  await ada.paste({ "text/html": `<p>top</p><table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table><p>end</p>` });
  await looks(ada, "top;a|b/c|d;end");
  await sleep(200);
  const before = await versionNow(ada);
  await ada.clickOn(cell(1, 1));
  await ada.click("Table");
  await ada.click("Delete row");
  await looks(ada, "top;c|d;end");
  await sleep(200);
  assert.deepEqual((await viewVersion(ada, before)).gone, []);
  await ada.click("Version history");
  await ada.clickOn(".revision");
  await looks(ada, "top;c|d;end", ".sheet.preview");
  const after = await versionNow(ada);
  assert.equal((await viewVersion(ada, after)).gone.length, 1);
  // Beside the version before, the row that went is still there, crossed out.
  await ada.click("Back");
  await askFor(ada, after, before);
  await ada.clickOn(".revision");
  await until("the row that went", () => ada.run(`[...document.querySelectorAll(".preview .grid tr:first-child .change.removed")].map((each) => each.textContent).join("|") === "a|b"`));
  await ada.sees("Ada Lovelace removed 2 characters");
};

// Another client may send any marks that the server accepts. The page and the
// server must still agree on what the tables are, and both must survive. SEED
// repeats a run.
export const strangeTables = async (world) => {
  const ada = await writer(world);
  await ada.type("abcdef");
  await sleep(200);
  const seed = Number(process.env.SEED ?? Math.floor(Math.random() * 1e9));
  let state = seed;
  const pick = (count) => { state = (state * 1103515245 + 12345) % 2147483648; return Math.floor((state / 2147483648) * count); };
  // Short tables first, then one that is wider than the page will show.
  const breaks = (index) => index < 100 && pick(12) === 0;
  const lines = Array.from({ length: 300 }, (_, index) => ({ words: pick(3) ? "" : `w${index}`, cell: !breaks(index) ? `${["t", "u"][Number(breaks(index))]}/r${pick(9)}/${pick(2) ? `c${pick(4)}` : `x${pick(300)}`}` : null, head: pick(6) === 0 }));
  const gone = ["t", "u", ...Array.from({ length: 9 }, (_, n) => `r${n}`), "c0", "c1", "c2", "c3"].filter(() => pick(3) === 0).flatMap((name) => [`table/t/gone/${name}`, `table/u/gone/${name}`]);
  const refused = await ada.run(`(async () => {
    const lines = ${JSON.stringify(lines)}, gone = ${JSON.stringify(gone)};
    const open = async () => {
      const socket = new WebSocket(location.href.replace("http", "ws") + "/socket");
      const welcome = await new Promise((done) => { socket.onopen = () => socket.send(JSON.stringify({ case: "hello", data: { identity: null, version: { seen: {} }, void: [] } })); socket.onmessage = ({ data }) => done(JSON.parse(data).data._0); });
      return { socket, site: welcome.identity.site, top: Math.max(...welcome.operations.map(({ change }) => (change.data.id?.counter ?? 0) + Math.max(0, (change.data.text?.length ?? 0) - 1))) };
    };
    const { socket, site, top } = await open();
    const operations = [];
    const add = (change) => operations.push({ site, seq: operations.length + 1, change });
    const text = lines.map((line) => line.words + "\\n").join("");
    add({ case: "insert", data: { id: { counter: top + 1, site }, after: null, text } });
    let counter = top + text.length;
    let at = top;
    for (const line of lines) {
      at += line.words.length + 1;
      for (const [name, value] of [["cell", line.cell], ["head", line.head ? "on" : null]]) if (value) add({ case: "mark", data: { id: { counter: ++counter, site }, from: { case: "before", data: { id: { counter: at, site } } }, to: { case: "after", data: { id: { counter: at, site } } }, name, value } });
    }
    // Not even the last paragraph, which has no line break, may join a table.
    add({ case: "mark", data: { id: { counter: ++counter, site }, from: { case: "end" }, to: { case: "end" }, name: "cell", value: "t/r1/c1" } });
    for (const key of gone) add({ case: "put", data: { id: { counter: ++counter, site }, key, value: "yes" } });
    socket.send(JSON.stringify({ case: "edit", data: { operations } }));
    await new Promise((done) => setTimeout(done, 500));
    socket.close();
    // Values that make no sense are turned away.
    const other = await open();
    const answer = new Promise((done) => { other.socket.onmessage = ({ data }) => { const message = JSON.parse(data); if (message.case === "refused") done(true); }; setTimeout(() => done(false), 2000); });
    other.socket.send(JSON.stringify({ case: "edit", data: { operations: [{ site: other.site, seq: 1, change: { case: "put", data: { id: { counter: other.top + 1, site: other.site }, key: "table/<b>/gone/x", value: "yes" } } }] } }));
    const refused = await answer;
    other.socket.close();
    return refused;
  })()`);
  assert.equal(refused, true);
  await until("the tables", async () => (await outline(ada)).includes("|"));
  const { text } = await exported(ada, "html");
  const there = await ada.run(`(() => {
    const page = new DOMParser().parseFromString(${JSON.stringify(text)}, "text/html");
    const table = (node) => [...node.querySelectorAll("tr")].map((row) => [...row.children].map((cell) => (cell.localName === "th" ? "#" : "") + [...cell.children].map((each) => each.textContent).join("+")).join("|")).join("/");
    return [...page.body.children].map((each) => each.localName === "table" ? table(each) : each.textContent).join(";");
  })()`);
  assert.equal(await outline(ada), there, `seed ${seed}`);
  assert.equal(await ada.run(`Math.max(...[...document.querySelectorAll(".grid tr")].map((row) => row.children.length)) >= 45`), true, `seed ${seed}`);
  // And it can still be written in.
  await ada.clickOn(".grid td p, .grid th p");
  await ada.type("still here");
  // Writing in a removed column brings it back, also in a part of the table
  // that was cut off and comes earlier, so look in all of them.
  await until("words in a cell", () => ada.run(`[...document.querySelectorAll(".grid")].some((grid) => grid.textContent.includes("still here"))`)).catch(async (error) => { throw new Error(`${error.message}, seed ${seed}, got ${await outline(ada)}`); });
};

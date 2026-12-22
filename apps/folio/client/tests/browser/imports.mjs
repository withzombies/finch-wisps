// Files from other programs, and our own files coming back.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { deflateRawSync } from "node:zlib";
import { until } from "./harness.mjs";
import { changeRole, pair, writer } from "./people.mjs";
import { give, looks, outline, png } from "./files.mjs";

const file = (name, text) => ({ name, type: "", data: Buffer.from(text).toString("base64") });
const told = (page) => page.run(`document.querySelector(".uploads").textContent`);
const says = (page, words) => until(words, async () => (await told(page)).includes(words)).catch(async (error) => { throw new Error(`${error.message}, got ${await told(page)}`); });

// What someone sees, without what differs between one drawing and another.
const drawn = (page) => page.run(`document.querySelector(".sheet:not(.preview) .text").innerHTML.replace(/ (?:src|title)="[^"]*"/g, "").replace(/ class="picked"| class=""/g, "")`);
const download = (page, format) => page.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/export/${format}").then(async (reply) => {
  const name = /filename="([^"]*)"/.exec(reply.headers.get("Content-Disposition"))[1];
  return { name, type: "", data: btoa(Array.from(new Uint8Array(await reply.arrayBuffer()), (each) => String.fromCharCode(each)).join("")) };
})`);

const rich = `<h1>Trees &amp; *stars*</h1><p>Some <b>bold</b>, <i>it<b>al</b>ic</i>, <u>under</u>, <s>gone</s>, <code>a|b_c</code> and <a href="https://x.test/a_(b)?c=1&amp;d">a link</a>. 1 &lt; 2 #no</p>
  <h2>Lists</h2><ul><li>one</li><li>two<ul><li>deep</li></ul></li></ul><ol><li>first</li><li>second</li></ol><blockquote>quoted</blockquote><pre>let x = 1;\n    if (x &lt; 2) {}</pre>
  <table><tr><th>Name</th><th>Size</th></tr><tr><td>Oak <b>tree</b></td><td>20|m</td></tr></table><p>last </p>`;

export const ourOwnFilesComeBack = async (world) => {
  const ada = await writer(world);
  await ada.fill("#title", "Trees");
  await ada.press("Enter");
  await ada.select(0);
  await ada.paste({ "text/html": rich });
  await until("the text", async () => (await outline(ada)).endsWith("last"));
  await give(ada, [png("a.png", 20, 10)]);
  await until("the picture", async () => (await outline(ada)).endsWith("[20]"));
  await until("it is saved", async () => (await download(ada, "text")).data.length > 200);
  const before = await drawn(ada);
  const files = [];
  for (const format of ["docx", "html", "markdown"]) files.push(await download(ada, format));
  for (const each of files) {
    const again = await writer(world, `u${files.indexOf(each)}`, "Someone");
    await give(again, [each]);
    await until(`${each.name} to come back`, async () => (await outline(again)).includes("last["));
    // Markdown has no place for the size of a picture, and it is its own size here.
    assert.equal((await drawn(again)).replaceAll(` width="20" height="10"`, ""), before.replaceAll(` width="20" height="10"`, ""), each.name);
  }
};

export const filesFromOtherPrograms = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  // Written by pandoc, with styles and numbering of its own.
  await give(ada, [{ name: "report.docx", type: "", data: readFileSync(new URL("./files/pandoc.docx", import.meta.url)).toString("base64") }]);
  await looks(lin, "Report;Some bold, italic, old, code and a link. Snake_case_word stays, 2 * 3 * 4 too, and *this*.;one;two;deep;deeper;three;first;second;quoted words;let x = 1;  if x < 2 { };#Name|#Size/Oak|20/Ash|a|b;Last [A hill 40] line");
  assert.deepEqual(await ada.run(`["h1", "blockquote", "pre", ".number", "a", ".grid td em"].map((each) => document.querySelectorAll(".text " + each).length)`), [1, 1, 2, 2, 1, 1]);
  // Nothing in a file runs, and pictures elsewhere are not fetched.
  await ada.run(`document.querySelector(".text").focus()`);
  await ada.run(`getSelection().selectAllChildren(document.querySelector(".text"))`);
  await give(ada, [file("bad.md", `# Hi <img src=x onerror="alert(1)">\n\n<script>alert(1)</script>\n\n[x](javascript:alert(1)) ![far](https://far.test/a.png) *fine*\n\n1. a\n2. b\n   - c\n`)]);
  await looks(ada, "Hi;x fine;a;b;c");
  assert.equal(await ada.run(`document.querySelectorAll(".text a, .text img, .text script").length`), 0);
  await says(ada, "2 pictures were left out");
  await ada.click("Dismiss");
  // Someone who may only suggest gets a suggestion.
  await give(lin, [file("old.txt", Buffer.from("caf\xe9\r\nbar", "latin1"))]);
  await until("a suggestion", () => ada.run(`[...document.querySelectorAll("ins")].map((each) => each.textContent).join("|") === "café|bar"`));
  await changeRole(ada, "lin", null);
  world.problems.length = 0;
};

export const filesThatCannotBeRead = async (world) => {
  const ada = await writer(world);
  await ada.type("here");
  const refused = async (each, words) => {
    await give(ada, [each]);
    await says(ada, words);
    assert.equal(await ada.text(), "here");
    await ada.click("Dismiss");
  };
  await refused(file("a.docx", "not a zip"), "The file is damaged.");
  await refused(file("a.zip", Buffer.concat([Buffer.from("PK\x05\x06"), Buffer.alloc(18)])), "There is no Markdown in it.");
  await refused(file("a.txt", "\n\n"), "There is no text in it.");
  await refused(file("a.txt", "x".repeat(2_000_001)), "more text than one document should hold");
  // A small file that swells to 200 MB.
  const packed = deflateRawSync(Buffer.alloc(200 * 1_048_576));
  const name = Buffer.from("word/document.xml");
  const head = (size, values) => { const made = Buffer.alloc(size); for (const [at, bytes, value] of values) made.writeUIntLE(value, at, bytes); return made; };
  const local = head(30, [[0, 4, 0x04034b50], [8, 2, 8], [18, 4, packed.length], [26, 2, name.length]]);
  const entry = head(46, [[0, 4, 0x02014b50], [10, 2, 8], [20, 4, packed.length], [28, 2, name.length]]);
  const end = head(22, [[0, 4, 0x06054b50], [8, 2, 1], [10, 2, 1], [12, 4, 46 + name.length], [16, 4, 30 + name.length + packed.length]]);
  const bomb = Buffer.concat([local, name, packed, entry, name, end]).toString("base64");
  await refused({ name: "bomb.docx", type: "", data: bomb }, "It holds more than fits in a document.");
};

export const importingANewDocument = async (world) => {
  const ada = await writer(world);
  await ada.run(`document.querySelector("a[aria-label='Your documents']").click()`);
  await until("the list", () => ada.run(`!!document.querySelector("#import-file:not(:disabled)")`));
  const long = Array.from({ length: 5000 }, (_, at) => `Paragraph ${at} of a **long** story that goes on.`).join("\n\n");
  await ada.run(`{
    const data = new DataTransfer();
    data.items.add(new File([${JSON.stringify(`# Old tale\n\n${long}\n`)}], "My tale.v2.md"));
    const field = document.querySelector("#import-file");
    field.files = data.files;
    field.dispatchEvent(new Event("change", { bubbles: true }));
  }`);
  await until("the story", () => ada.run(`document.querySelectorAll(".text p").length === 5000 && document.querySelector(".text h1").textContent === "Old tale"`));
  assert.equal(await ada.run(`document.querySelector("#title").value`), "My tale.v2");
  await ada.press("Mod+Z");
  await until("one step to undo it", async () => (await ada.text()) === "");
  // The next new document does not get it again.
  await ada.run(`document.querySelector("a[aria-label='Your documents']").click()`);
  await until("the list again", () => ada.run(`!!document.querySelector("#import-file")`));
  await ada.click("New document");
  await ada.ready();
  assert.equal(await ada.text(), "");
};

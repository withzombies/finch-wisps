// Files from other programs, and our own files coming back.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { deflateRawSync } from "node:zlib";
import { sleep, until } from "./harness.mjs";
import { changeRole, pair, writer } from "./people.mjs";
import { give, looks, outline, png, zip } from "./files.mjs";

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
  await until("the title", () => ada.run(`document.querySelector("#title").value === "My tale.v2"`));
  await ada.press("Mod+Z");
  await until("one step to undo it", async () => (await ada.text()) === "");
  // The next new document does not get it again.
  await ada.run(`document.querySelector("a[aria-label='Your documents']").click()`);
  await until("the list again", () => ada.run(`!!document.querySelector("#import-file")`));
  await ada.click("New document");
  await ada.ready();
  assert.equal(await ada.text(), "");
};

const xml = (name, inside) => `<w:${name} xmlns:w="w" xmlns:w14="w14" xmlns:w15="w15" xmlns:r="r" xmlns:m="m" xmlns:a="a" xmlns:wps="wps" xmlns:mc="mc" xmlns:v="v">${inside}</w:${name}>`;
const run = (text) => `<w:r><w:t xml:space="preserve">${text}</w:t></w:r>`;
const para = (...inside) => `<w:p>${inside.join("")}</w:p>`;
const field = (code, shown) => `<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> ${code} </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>${run(shown)}<w:r><w:fldChar w:fldCharType="end"/></w:r>`;
const mark = (kind, id) => (kind === "Reference" ? `<w:r><w:commentReference w:id="${id}"/></w:r>` : `<w:commentRange${kind} w:id="${id}"/>`);
const remark = (id, author, text) => `<w:comment w:id="${id}" w:author="${author}" w:date="2024-03-01T10:00:00Z"><w:p w14:paraId="P${id}">${run(text)}</w:p></w:comment>`;
const rels = (targets) => `<Relationships>${Object.entries(targets).map(([id, target]) => `<Relationship Id="${id}" Target="${target}"/>`).join("")}</Relationships>`;
const box = (words) => `<w:r><mc:AlternateContent><mc:Choice><w:drawing><wps:txbx><w:txbxContent>${para(run(words))}</w:txbxContent></wps:txbx></w:drawing></mc:Choice><mc:Fallback><w:pict><v:textbox><w:txbxContent>${para(run(words))}</w:txbxContent></v:textbox></w:pict></mc:Fallback></mc:AlternateContent></w:r>`;

// Everything a Word document keeps outside its running text.
const fullDocument = (extra = "") => ({ name: "full.docx", type: "", data: zip({
  "word/document.xml": xml("document", `<w:body>
    ${para(run("One 😀 "), mark("Start", 0), run("doubtful"), "<w:bookmarkEnd/>", mark("Start", 1), run(" number"), mark("End", 0), mark("End", 1), mark("Reference", 0), mark("Reference", 1), run(" here"), '<w:r><w:footnoteReference w:id="4"/></w:r>', run("."))}
    ${mark("Start", 2)}${para(run("Whole"))}${para(run("stretch"))}${mark("End", 2)}${para(run("then a place"), mark("Reference", 2), mark("Reference", 3), run(" and"), '<w:r><w:endnoteReference w:id="7"/></w:r>', "<w:del><w:r><w:delText>old</w:delText></w:r></w:del>")}
    ${para(run("Beside"), box("In a box"))}
    ${para("<m:oMath><m:r><m:t>x=</m:t></m:r><m:f><m:num><m:r><m:t>a+b</m:t></m:r></m:num><m:den><m:r><m:t>2</m:t></m:r></m:den></m:f></m:oMath>")}
    <w:tbl><w:tr><w:tc>${para(run("a"))}</w:tc><w:sdt><w:sdtContent><w:tc>${para(run("b"))}</w:tc></w:sdtContent></w:sdt></w:tr></w:tbl>
    ${extra}
    <w:sectPr><w:headerReference w:type="default" r:id="h1"/><w:headerReference w:type="first" r:id="h2"/><w:footerReference w:type="default" r:id="f1"/><w:footerReference w:type="even" r:id="f2"/></w:sectPr></w:body>`),
  "word/_rels/document.xml.rels": rels({ h1: "header1.xml", h2: "header2.xml", f1: "footer1.xml", f2: "footer2.xml" }),
  "word/header1.xml": xml("hdr", para(run("ACME secret"), '<w:r><w:pict><v:shape id="PowerPlusWaterMarkObject1"><v:textpath string="DRAFT"/></v:shape></w:pict></w:r>')),
  "word/header2.xml": xml("hdr", para(run("never shown"))),
  "word/footer1.xml": xml("ftr", para(run("Page "), field("PAGE", "3"), run(" of "), field("NUMPAGES", "9")) + para(run("Copyright "), '<w:hyperlink r:id="x">' + run("us") + "</w:hyperlink>")),
  "word/footer2.xml": xml("ftr", para(run("nor this"))),
  "word/_rels/footer1.xml.rels": rels({ x: "https://acme.test/" }),
  "word/footnotes.xml": xml("footnotes", `<w:footnote w:id="0">${para("<w:r><w:separator/></w:r>")}</w:footnote><w:footnote w:id="4">${para("<w:r><w:footnoteRef/></w:r>", run(" See "), '<w:hyperlink r:id="x">' + run("this") + "</w:hyperlink>")}${para(run("and more"))}</w:footnote>`),
  "word/_rels/footnotes.xml.rels": rels({ x: "https://note.test/" }),
  "word/endnotes.xml": xml("endnotes", `<w:endnote w:id="7">${para(run("The end"))}</w:endnote>`),
  "word/comments.xml": xml("comments", remark(0, "Grace Hopper", "Is it?") + remark(1, "Alan", "It is") + remark(2, "Alan", "All of it") + remark(3, "", "long ".repeat(1200))),
  "word/commentsExtended.xml": xml("commentsEx", '<w15:commentEx w15:paraId="P0" w15:done="0"/><w15:commentEx w15:paraId="P1" w15:paraIdParent="P0" w15:done="0"/><w15:commentEx w15:paraId="P2" w15:done="1"/>'),
}) });

const fullLook = "ACME secret;One 😀 doubtful number here.;Whole;stretch;then a place and;Beside;In a box;x=(a+b)/2;a|b;Copyright us;See thisand more;The end";
const remarks = (page) => page.run(`[...document.querySelectorAll(".remarks .thread")].map((each) => [each.querySelector(".quote").textContent, ...[...each.querySelectorAll(".messages li")].map((one) => one.querySelector(".who").textContent + "|" + one.querySelector(".words").textContent.slice(0, 60))])`);

export const nothingInAWordFileIsLost = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await give(ada, [fullDocument()]);
  await looks(lin, fullLook);
  await says(ada, "Its 4 comments are under your name, and each says who wrote it. Its watermark “DRAFT” was left out. What was at the top and bottom of each page is now at the start and end of the text. Tracked changes were taken as accepted.");
  await lin.click("Comments");
  const wanted = [
    ["doubtful number", "Ada Lovelace|Grace Hopper, 1 March 2024:\nIs it?", "Ada Lovelace|Alan, 1 March 2024:\nIt is"],
    ["place", `Ada Lovelace|${`Someone, 1 March 2024:\n${"long ".repeat(12)}`.slice(0, 60)}`, `Ada Lovelace|${"long ".repeat(13).slice(0, 60)}`],
  ];
  await until("the open comments", async () => (await remarks(lin)).length === 2);
  assert.deepEqual((await remarks(lin)).map((each) => each.map((one) => one.replace(/\|(?:g |ng |ong )/, "|long ").slice(0, 60))), wanted.map((each) => each.map((one) => one.slice(0, 60))));
  await lin.click("1 resolved");
  await until("the resolved one", async () => (await remarks(lin)).some((each) => each[0] === "Whole stretch" && each[1].endsWith("All of it")));
  assert.deepEqual(await ada.run(`[...document.querySelectorAll(".text a")].map((each) => each.href)`), ["https://acme.test/", "https://note.test/"]);
};

export const commentsOfAFileFindTheirWords = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  // After words that are there, before a table, and as a suggestion.
  await ada.type("before after");
  await until("the words", async () => (await lin.text()) === "before after");
  await lin.select(7);
  await give(lin, [fullDocument()]);
  await until("the file", async () => (await ada.text()).includes("Copyright us"));
  await ada.click("Comments");
  await until("the comments", async () => (await remarks(ada)).length === 2);
  assert.deepEqual((await remarks(ada)).map((each) => each[0]), ["doubtful number", "place"]);
  assert.match((await remarks(ada))[0][1], /^Lin[^|]*\|Grace Hopper/);
  // Who may only suggest can take it all back as well.
  await lin.press("Mod+Z");
  await until("the words alone", async () => (await ada.text()) === "before after");
  await until("no comments", async () => (await remarks(ada)).length === 0);
};

export const aFileInACellKeepsItsComments = async (world) => {
  const ada = await writer(world);
  await ada.paste({ "text/html": "<table><tr><td>one</td><td>two</td></tr></table>" });
  await until("the table", async () => (await ada.text()).includes("two"));
  await ada.select(1);
  await give(ada, [fullDocument()]);
  await until("the file", async () => (await ada.text()).includes("Copyright us"));
  await ada.click("Comments");
  await until("the comments", async () => (await remarks(ada)).length === 2);
  assert.deepEqual((await remarks(ada)).map((each) => each[0]), ["doubtful number", "place"]);
};

export const notesInMarkdown = async (world) => {
  const ada = await writer(world);
  await give(ada, [file("notes.md", "A claim[^b] and[^a], not [^c].\n\n[^a]: Second *one*.\n\n    More.\n[^b]: First [link](https://x.test/)\ngoes on\n\n```\n[^d]: code\n```\n\nLast[^b]\n\n[^e]: Alone\n")]);
  await looks(ada, "A claim and, not [^c].;[^d]: code;Last;;First link goes on;Second one.More.;First link goes on;Alone");
};

export const undoingAnImportTakesItsComments = async (world) => {
  const { ada, lin } = await pair(world);
  await give(ada, [fullDocument()]);
  await ada.click("Comments");
  await lin.click("Comments");
  const open = async (page, count) => until(`${count} comments`, async () => (await remarks(page)).length === count).catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await remarks(page))}`); });
  await open(ada, 2);
  await open(lin, 2);
  await ada.select(0);
  await ada.press("Mod+Z");
  await until("the text gone", async () => (await ada.text()) === "");
  await open(ada, 0);
  await open(lin, 0);
  assert.equal(await ada.shows("1 resolved"), false);
  await ada.press("Mod+Shift+Z");
  await open(lin, 2);
  assert.deepEqual((await remarks(lin)).map((each) => each[0]), ["doubtful number", "place"]);
  await lin.sees("1 resolved");
  // A conversation that someone has joined stays.
  await lin.clickOn(".remarks .thread .quote");
  await until("a place to answer", () => lin.run(`!!document.querySelector("[id^=reply-]")`));
  await lin.fill("[id^=reply-]", "I think so");
  await sleep(100);
  await lin.click("Reply");
  await until("the answer", async () => (await remarks(ada))[0].length === 4);
  await ada.select(0);
  await ada.press("Mod+Z");
  await open(ada, 1);
  assert.equal((await remarks(ada))[0].length, 4);
};

export const commentsComeBackFromWord = async (world) => {
  const ada = await writer(world);
  await give(ada, [fullDocument()]);
  await until("the file", async () => (await ada.text()).includes("Copyright us"));
  // The server makes the file, and the comments reach it after the text: five, one of them resolved.
  await until("the comments on the server", async () => {
    const kinds = await ada.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/activity").then((reply) => reply.json()).then((all) => all.map((each) => each.kind))`);
    return kinds.includes("resolved") && kinds.filter((each) => each === "commented").length === 5;
  });
  const file = await download(ada, "docx");
  const bare = await download(ada, "docx?comments=no");
  const again = await writer(world, "cy", "Cy Twombly");
  await give(again, [file]);
  await until("the file again", async () => (await again.text()).includes("Copyright us"));
  await again.click("Comments");
  await until("the open comments", async () => (await remarks(again)).length === 2);
  const [first] = await remarks(again);
  assert.equal(first[0], "doubtful number");
  assert.match(first[1], /^Cy Twombly\|Ada Lovelace, \d+ \w+ \d+:\nGrace Hopper, 1 March 2024/);
  assert.equal(first.length, 3);
  await again.sees("1 resolved");
  const without = await writer(world, "di", "Di");
  await give(without, [bare]);
  await until("the bare file", async () => (await without.text()).includes("Copyright us"));
  assert.equal(await without.run(`document.querySelectorAll(".anchor").length`), 0);
};

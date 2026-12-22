// The text of a Word document, as the paragraphs that paste.js makes of HTML.
// Folio keeps what it has a use for: headings, lists, tables, pictures, links
// and the simple looks. It has no place for some of the rest, which must not
// vanish without a word: headers and footers go around the text, text boxes after their paragraph, and `told` says so. Tracked changes
// are taken as accepted. Runs carry the numbers of the comments on them.

const named = (node, name) => [...(node?.children ?? [])].filter((each) => each.localName === name);
const firstNamed = (node, ...names) => names.reduce((at, name) => named(at, name)[0], node);
const valueOf = (node, name = "val") => [...(node?.attributes ?? [])].find((each) => each.localName === name)?.value;
const isOn = (node) => Boolean(node) && !["0", "false", "none", "off"].includes(valueOf(node) ?? "1");

// Children, also those that stand in a content control.
const through = (node, name) => [...(node?.children ?? [])].flatMap((each) => (each.localName === name ? [each] : ["sdt", "sdtContent", "ins", "customXml"].includes(each.localName) ? through(each, name) : []));

const pageField = /^\s*(?:PAGE|NUMPAGES|SECTIONPAGES)\b/i;
// What is left of "Page 1 of 9" without the numbers.
const justPages = /^\W*(?:page|seite|pagina|página|side|sida|strona)?\W*(?:of|von|de|di|van|af|av|z)?\W*$/iu;

const inks = { red: [[0, 18], [335, 361]], orange: [[18, 70]], green: [[70, 190]], blue: [[190, 260]], purple: [[260, 335]] };
const markers = { yellow: "orange", darkYellow: "orange", green: "green", darkGreen: "green", cyan: "blue", darkCyan: "blue", blue: "blue", darkBlue: "blue", magenta: "purple", darkMagenta: "purple", red: "red", darkRed: "red", lightGray: "gray", darkGray: "gray" };

// The one of our few colours that comes nearest, or none for black and white.
const nearestColour = (hex) => {
  if (!/^[0-9a-f]{6}$/i.test(hex ?? "")) return undefined;
  const [red, green, blue] = [0, 2, 4].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255);
  const [most, least] = [Math.max(red, green, blue), Math.min(red, green, blue)];
  if (most < 0.2 || least > 0.97) return undefined;
  if (most - least < 0.08) return most > 0.3 ? "gray" : undefined;
  const turn = most === red ? ((green - blue) / (most - least) + 6) % 6 : most === green ? (blue - red) / (most - least) + 2 : (red - green) / (most - least) + 4;
  return Object.keys(inks).find((name) => inks[name].some(([from, to]) => turn * 60 >= from && turn * 60 < to));
};

const fromWord = async (blob) => {
  const archive = await unzip(blob);
  const parse = async (name) => {
    const file = await archive.read(name);
    const read = file && new DOMParser().parseFromString(await file.text(), "application/xml");
    return read && !read.querySelector("parsererror") ? read : null;
  };
  const page = await parse("word/document.xml");
  const body = firstNamed(page?.documentElement, "body");
  if (!body) throw new Error("It is not a Word document that can be read here.");

  const targetsOf = async (part) => new Map([...(await parse(`word/_rels/${part}.rels`))?.documentElement.children ?? []].map((each) => [each.getAttribute("Id"), each.getAttribute("Target") ?? ""]));
  let targets = await targetsOf("document.xml");
  const styles = new Map();
  for (const each of named((await parse("word/styles.xml"))?.documentElement, "style")) styles.set(valueOf(each, "styleId"), each);
  const numbering = (await parse("word/numbering.xml"))?.documentElement;
  const schemes = new Map(named(numbering, "abstractNum").map((each) => [valueOf(each, "abstractNumId"), each]));
  const lists = new Map(named(numbering, "num").map((each) => [valueOf(each, "numId"), schemes.get(valueOf(firstNamed(each, "abstractNumId")))]));

  // A style and those it is based on.
  const lineage = (id) => {
    const found = [];
    for (let style = styles.get(id); style && found.length < 12; style = styles.get(valueOf(firstNamed(style, "basedOn")))) found.push(style);
    return found;
  };
  const known = new Map();
  const blockOf = (id) => {
    if (known.has(id)) return known.get(id);
    const all = lineage(id);
    const names = all.map((each) => (valueOf(firstNamed(each, "name")) ?? "").toLowerCase());
    const outline = all.map((each) => valueOf(firstNamed(each, "pPr", "outlineLvl"))).find(Boolean);
    const level = names.map((name) => /^(?:heading|title)(?: (\d))?$/.exec(name)).find(Boolean)?.[1] ?? (names.includes("title") ? 1 : outline !== undefined && outline < 9 ? Number(outline) + 1 : 0);
    const block = level ? `h${Math.min(level, 3)}` : names.some((name) => /\bquote$|^block text$/.test(name)) ? "quote" : names.some((name) => /^(?:code|html preformatted|macro text|source code|plain text)/.test(name)) ? "code" : undefined;
    known.set(id, block);
    return block;
  };

  let paragraphs = [];
  let runs = [];
  let boxes = [];
  // Read something that goes elsewhere, with the addresses of its own part.
  const apart = async (work, part) => {
    const before = [paragraphs, runs, boxes, targets];
    [paragraphs, runs, boxes, targets] = [[], [], [], part ? await targetsOf(part) : targets];
    await work();
    const made = paragraphs;
    [paragraphs, runs, boxes, targets] = before;
    return made;
  };

  const { count: commentCount, threads, threadOf } = await wordComments(parse);
  const open = new Set();
  const anchored = new Set();
  const push = (run) => {
    const threads = [...new Set([...open, ...(run.notes ?? [])])];
    for (const each of threads) anchored.add(each);
    runs.push(threads.length ? { ...run, notes: threads } : run);
  };
  // A comment on a place and not on words gets the word before it.
  const anchorLast = (thread, places) => {
    const found = places.findLast((each) => each.length);
    if (!found) return;
    const last = found[found.length - 1];
    const start = last.text.search(/\S+\s*$/);
    if (start > 0) found.splice(-1, 1, { ...last, text: last.text.slice(0, start) }, { ...last, text: last.text.slice(start) });
    found[found.length - 1].notes = [...(last.notes ?? []), thread];
    anchored.add(thread);
  };
  const takeComment = (each) => {
    const thread = threadOf.get(valueOf(each, "id"));
    if (thread === undefined) return;
    if (each.localName === "commentRangeStart") { if (!anchored.has(thread)) open.add(thread); return; }
    open.delete(thread);
    if (each.localName === "commentReference" && !anchored.has(thread)) anchorLast(thread, [...paragraphs.map((one) => one.runs), runs]);
  };
  const isComment = (each) => /^comment(?:RangeStart|RangeEnd|Reference)$/.test(each.localName);

  const noted = { footnote: null, endnote: null };
  for (const kind of Object.keys(noted)) noted[kind] = new Map(named((await parse(`word/${kind}s.xml`))?.documentElement, kind).map((each) => [valueOf(each, "id"), each]));
  let notes = 0;
  let inNote = false;
  // The words of a note go where its number was.
  const cite = async (kind, id) => {
    const body = noted[kind].get(id);
    if (!body || inNote) return;
    inNote = true;
    const made = await apart(() => takeBlocks(body), `${kind}s.xml`);
    inNote = false;
    const first = made.find((each) => each.runs.length)?.runs[0];
    if (first) first.text = first.text.trimStart();
    for (const each of made) each.runs = each.runs.filter((run) => run.text);
    for (const run of noteRuns(made, `w${notes++}`, kind === "endnote")) push(run);
  };

  let atEdge = false;
  let lostDrawings = 0;
  let lostSymbols = 0;
  const watermarks = new Set();
  let tables = 0;
  const pictures = new Map();
  for (const name of archive.names) if (/^word\/media\//.test(name)) pictures.set(name, null);

  const styleOfParagraph = (properties) => {
    const id = valueOf(firstNamed(properties, "pStyle"));
    const style = {};
    const block = blockOf(id) ?? (valueOf(firstNamed(properties, "outlineLvl")) < 9 ? `h${Math.min(3, Number(valueOf(firstNamed(properties, "outlineLvl"))) + 1)}` : undefined);
    const counted = [properties, ...lineage(id).map((each) => firstNamed(each, "pPr"))].map((each) => firstNamed(each, "numPr")).find(Boolean);
    const list = lists.get(valueOf(firstNamed(counted, "numId")));
    const level = Math.min(8, Math.max(0, parseInt(valueOf(firstNamed(counted, "ilvl")) ?? "0", 10) || 0));
    const format = list && valueOf(firstNamed(named(list, "lvl").find((each) => valueOf(each, "ilvl") === String(level)), "numFmt"));
    if (block) style.block = block;
    else if (list && format !== "none") style.block = !format || format === "bullet" ? "bullet" : "number";
    if (!block && list && level) style.indent = String(level);
    const side = { center: "center", right: "right", end: "right", both: "justify", distribute: "justify" }[valueOf(firstNamed(properties, "jc"))];
    if (side) style.align = side;
    return style;
  };

  const lookOf = (properties, block, link) => {
    const id = valueOf(firstNamed(properties, "rStyle"));
    const all = [properties, ...lineage(id).map((each) => firstNamed(each, "rPr"))];
    const find = (name) => all.map((each) => firstNamed(each, name)).find(Boolean);
    const look = {};
    if (isOn(find("b")) && !/^h/.test(block ?? "")) look.bold = "on";
    if (isOn(find("i"))) look.italic = "on";
    if (isOn(find("strike")) || isOn(find("dstrike"))) look.strike = "on";
    if (isOn(find("u")) && !link) look.underline = "on";
    if (block !== "code" && /mono|courier|consol|menlo/i.test(valueOf(find("rFonts"), "ascii") ?? "")) look.code = "on";
    const colour = link ? undefined : nearestColour(valueOf(firstNamed(properties, "color")));
    if (colour) look.color = colour;
    const wash = markers[valueOf(find("highlight"))] ?? nearestColour(valueOf(firstNamed(properties, "shd"), "fill"));
    if (wash) look.highlight = wash;
    return look;
  };

  const add = (text, attributes) => {
    const clean = cleanText(text).replaceAll("\n", " ");
    if (clean && !(atEdge && fields.some((field) => field.isPage))) push({ text: clean, attributes });
  };

  const takeDrawing = async (drawing, attributes) => {
    const inner = [...drawing.getElementsByTagName("*")];
    const isIn = (each, others) => others.some((other) => other !== each && other.contains(each));
    const texts = inner.filter((each) => each.localName === "txbxContent");
    const all = inner.filter((each) => !isIn(each, texts));
    // Word puts what stands behind every page into the headers, under this name.
    if (atEdge && all.some((each) => /watermark/i.test(`${valueOf(each, "id")} ${valueOf(each, "name")}`))) {
      const words = [...all.map((each) => (each.localName === "textpath" ? valueOf(each, "string") : "")), ...texts.map((each) => each.textContent)].join(" ");
      watermarks.add(cleanText(words).replace(/\s+/g, " ").trim().slice(0, 100));
      return;
    }
    for (const each of texts.filter((one) => !isIn(one, texts))) boxes.push(each);
    // Words drawn as a shape.
    for (const each of all.filter((one) => one.localName === "textpath")) add(valueOf(each, "string") ?? "", attributes);
    const blips = all.filter((each) => each.localName === "blip" || each.localName === "imagedata");
    for (const blip of blips) await takePicture(blip, all, attributes, blips.length === 1);
    if (!blips.length && all.some((each) => each.localName === "graphicData" && /chart|diagram/.test(valueOf(each, "uri")))) lostDrawings++;
  };

  const takePicture = async (blip, all, attributes, isAlone) => {
    const target = targets.get(valueOf(blip, "embed") ?? valueOf(blip, "id"));
    const name = target?.startsWith("/") ? target.slice(1) : `word/${target}`;
    if (!pictures.has(name)) { lostDrawings++; return; }
    if (!pictures.get(name)) pictures.set(name, await archive.read(name));
    const alt = cleanText(valueOf(all.find((each) => each.localName === "docPr"), "descr") ?? "").replaceAll("\n", " ").slice(0, 500);
    const width = isAlone && chosenWidth(String(Math.round(Number(valueOf(all.find((each) => each.localName === "extent"), "cx")) / 9525)));
    push({ text: imageChar, attributes: { ...attributes, ...(alt ? { alt } : {}), ...(width ? { width: String(width) } : {}) }, source: pictures.get(name) });
  };

  // Word also writes links as fields: the address, a separator and the words.
  const fields = [];
  const takeField = (part) => {
    const kind = valueOf(part, "fldCharType");
    if (kind === "begin") fields.push({ code: "", link: undefined });
    if (kind === "end") fields.pop();
    const field = fields[fields.length - 1];
    if (kind === "separate" && field) field.link = safeLink(/^\s*HYPERLINK\s+"([^"]+)"/.exec(field.code)?.[1] ?? "") ?? undefined;
    if (kind === "separate" && field) field.isPage = pageField.test(field.code);
    if (part.localName === "instrText" && field) field.code += part.textContent;
  };

  const takeInline = async (node, style, around, breaks) => {
    for (const each of node.children) {
      const link = around ?? fields.findLast((field) => field.link)?.link;
      if (each.localName === "r") {
        const properties = firstNamed(each, "rPr");
        for (const mark of named(each, "commentReference")) takeComment(mark);
        if (isOn(firstNamed(properties, "vanish"))) continue;
        const attributes = { ...lookOf(properties, style.block, link), ...(link ? { link } : {}) };
        for (const part of each.children) {
          if (part.localName === "t") add(part.textContent, attributes);
          else if (["fldChar", "instrText"].includes(part.localName)) takeField(part);
          else if (part.localName === "tab") add("\t", attributes);
          else if (part.localName === "noBreakHyphen") add("-", attributes);
          else if (part.localName === "cr" || (part.localName === "br" && !["page", "column"].includes(valueOf(part, "type")))) breaks();
          else if (["drawing", "pict", "object"].includes(part.localName)) await takeDrawing(part, link ? { link } : {});
          else if (part.localName === "AlternateContent") for (const drawing of (firstNamed(part, "Choice") ?? firstNamed(part, "Fallback"))?.children ?? []) await takeDrawing(drawing, link ? { link } : {});
          else if (part.localName === "footnoteReference") await cite("footnote", valueOf(part, "id"));
          else if (part.localName === "endnoteReference") await cite("endnote", valueOf(part, "id"));
          else if (part.localName === "ruby") for (const base of named(part, "rubyBase")) await takeInline(base, style, link, breaks);
          else if (part.localName === "sym") {
            const code = parseInt(valueOf(part, "char"), 16);
            // The private numbers mean something only in one font.
            if (code >= 32 && code < 0xd800) add(String.fromCharCode(code), attributes); else lostSymbols++;
          }
        }
      } else if (each.localName === "hyperlink") {
        await takeInline(each, style, safeLink(targets.get(valueOf(each, "id")) ?? "") ?? link, breaks);
      } else if (isComment(each)) takeComment(each);
      else if (["oMath", "oMathPara"].includes(each.localName)) add(formula(each).replace(/; $/, ""), {});
      else if (["del", "moveFrom"].includes(each.localName)) {
        for (const mark of each.getElementsByTagName("*")) if (mark.localName === "commentReference") takeComment(mark);
      } else if (each.localName === "fldSimple" && atEdge && pageField.test(valueOf(each, "instr"))) continue;
      else if (["ins", "moveTo", "smartTag", "sdt", "sdtContent", "fldSimple", "customXml", "dir", "bdo"].includes(each.localName)) await takeInline(each, style, link, breaks);
    }
  };

  const cellSpan = (cell) => Math.min(60, Math.max(1, parseInt(valueOf(firstNamed(cell, "tcPr", "gridSpan")) ?? "1", 10) || 1));
  const takeTable = async (table) => {
    const rows = through(table, "tr").filter((row) => !firstNamed(row, "trPr", "del")).map((row) => ({
      isHeader: isOn(firstNamed(row, "trPr", "tblHeader")),
      cells: through(row, "tc").flatMap((cell) => [cell, ...Array(cellSpan(cell) - 1).fill(null)]),
    }));
    const width = Math.max(0, ...rows.map((row) => row.cells.length));
    const outer = paragraphs;
    // The same limits as for tables in HTML.
    const isShown = rows.length * width >= 2 && width <= maxColumns && rows.length * width <= 2000;
    const name = `w${tables++}`;
    for (const [at, { cells }] of rows.entries()) {
      for (let column = 0; column < width; column++) {
        const cell = cells[column];
        paragraphs = [];
        if (cell) await takeBlocks(cell, false);
        const isHeader = rows[0].isHeader && at === 0;
        const made = paragraphs.length ? paragraphs : [{ runs: [], style: {} }];
        for (const each of made) {
          if (isShown) each.style = { ...each.style, cell: `${name}/r${at}/c${String(column).padStart(2, "0")}`, ...(isHeader ? { head: "on" } : {}) };
          if (isShown && isHeader) for (const run of each.runs) delete run.attributes.bold;
          if (isShown || each.runs.length) outer.push(each);
        }
      }
    }
    paragraphs = outer;
  };

  const takeBlocks = async (node, tablesToo = true) => {
    for (const each of node.children) {
      if (each.localName === "p") {
        const style = styleOfParagraph(firstNamed(each, "pPr"));
        const finish = () => { paragraphs.push({ runs, style: { ...style } }); runs = []; };
        await takeInline(each, style, undefined, finish);
        finish();
        for (const box of boxes.splice(0)) paragraphs.push(...(await apart(() => takeBlocks(box, tablesToo))).filter((one) => one.runs.length || one.style.cell));
      } else if (isComment(each)) takeComment(each);
      else if (["oMath", "oMathPara"].includes(each.localName)) {
        paragraphs.push({ runs: [{ text: cleanText(formula(each)).replaceAll("\n", " "), attributes: {} }].filter((run) => run.text), style: {} });
      } else if (each.localName === "tbl") {
        if (tablesToo) await takeTable(each);
        // A table in a cell gives its words to the cell.
        else for (const cell of [...each.getElementsByTagName("*")].filter((inner) => inner.localName === "tc")) if (!named(cell, "tbl").length) await takeBlocks(cell, false);
      } else if (["sdt", "sdtContent", "ins", "customXml"].includes(each.localName)) await takeBlocks(each, tablesToo);
    }
  };
  await takeBlocks(body);

  // Each header and footer that some page shows, once, without page numbers.
  const main = targets;
  const settings = (await parse("word/settings.xml"))?.documentElement;
  const edge = async (kind) => {
    const found = [];
    const seen = new Set();
    atEdge = true;
    for (const section of [...body.getElementsByTagName("*")].filter((each) => each.localName === "sectPr")) {
      for (const each of named(section, `${kind}Reference`)) {
        const type = valueOf(each, "type");
        if (type === "first" && !isOn(firstNamed(section, "titlePg")) || type === "even" && !isOn(firstNamed(settings, "evenAndOddHeaders"))) continue;
        const part = main.get(valueOf(each, "id"))?.split("/").pop();
        const root = part && (await parse(`word/${part}`))?.documentElement;
        if (!root) continue;
        const words = (one) => one.runs.map((run) => run.text).join("");
        const made = (await apart(() => takeBlocks(root), part)).filter((one) => one.style.cell || (/[\p{L}\p{N}\ufffc]/u.test(words(one)) && !justPages.test(words(one))));
        const key = made.map(words).join("\n");
        if (made.some((one) => one.runs.length) && !seen.has(key)) { seen.add(key); found.push(...made); }
      }
    }
    atEdge = false;
    return found;
  };
  const [headers, footers] = [await edge("header"), await edge("footer")];
  paragraphs = [...headers, ...paragraphs, ...footers];
  for (const thread of threads.keys()) if (!anchored.has(thread)) anchorLast(thread, paragraphs.map((each) => each.runs));

  const isTracked = [...body.getElementsByTagName("*")].some((each) => ["ins", "del", "moveFrom", "moveTo"].includes(each.localName));
  const told = [
    commentCount && `${commentCount === 1 ? "Its comment is" : `Its ${commentCount} comments are`} under your name, and ${commentCount === 1 ? "says" : "each says"} who wrote it.`,
    ...[...watermarks].map((words) => (words ? `Its watermark “${words}” was left out.` : "The picture behind its pages was left out.")),
    headers.length + footers.length && `What was at the ${headers.length ? footers.length ? "top and bottom" : "top" : "bottom"} of each page is now at the ${headers.length ? footers.length ? "start and end" : "start" : "end"} of the text.`,
    isTracked && "Tracked changes were taken as accepted.",
    lostDrawings && `${lostDrawings === 1 ? "A chart, diagram or linked picture was" : `${lostDrawings} charts, diagrams or linked pictures were`} left out.`,
    lostSymbols && `${lostSymbols === 1 ? "A symbol was" : `${lostSymbols} symbols were`} left out, because only Word's own fonts have them.`,
  ].filter(Boolean);
  return { paragraphs, threads, told };
};

// The text of a Word document, as the paragraphs that paste.js makes of HTML.
// Folio keeps what it has a use for: headings, lists, tables, pictures, links
// and the simple looks. Headers, footnotes and comments are left behind, and of
// tracked changes the text as it would be if they were accepted is taken.

const named = (node, name) => [...(node?.children ?? [])].filter((each) => each.localName === name);
const firstNamed = (node, ...names) => names.reduce((at, name) => named(at, name)[0], node);
const valueOf = (node, name = "val") => [...(node?.attributes ?? [])].find((each) => each.localName === name)?.value;
const isOn = (node) => Boolean(node) && !["0", "false", "none", "off"].includes(valueOf(node) ?? "1");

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

  const targets = new Map();
  for (const each of (await parse("word/_rels/document.xml.rels"))?.documentElement.children ?? []) targets.set(each.getAttribute("Id"), each.getAttribute("Target") ?? "");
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
    if (clean) runs.push({ text: clean, attributes });
  };

  const takePicture = async (drawing, attributes) => {
    const all = [...drawing.getElementsByTagName("*")];
    const blip = all.find((each) => each.localName === "blip" || each.localName === "imagedata");
    const target = targets.get(valueOf(blip, "embed") ?? valueOf(blip, "id"));
    const name = target?.startsWith("/") ? target.slice(1) : `word/${target}`;
    if (!pictures.has(name)) return;
    if (!pictures.get(name)) pictures.set(name, await archive.read(name));
    const alt = cleanText(valueOf(all.find((each) => each.localName === "docPr"), "descr") ?? "").replaceAll("\n", " ").slice(0, 500);
    const width = chosenWidth(String(Math.round(Number(valueOf(all.find((each) => each.localName === "extent"), "cx")) / 9525)));
    runs.push({ text: imageChar, attributes: { ...attributes, ...(alt ? { alt } : {}), ...(width ? { width: String(width) } : {}) }, source: pictures.get(name) });
  };

  // Word also writes links as fields: the address, a separator and the words.
  const fields = [];
  const takeField = (part) => {
    const kind = valueOf(part, "fldCharType");
    if (kind === "begin") fields.push({ code: "", link: undefined });
    if (kind === "end") fields.pop();
    const field = fields[fields.length - 1];
    if (kind === "separate" && field) field.link = safeLink(/^\s*HYPERLINK\s+"([^"]+)"/.exec(field.code)?.[1] ?? "") ?? undefined;
    if (part.localName === "instrText" && field) field.code += part.textContent;
  };

  const takeInline = async (node, style, around, breaks) => {
    for (const each of node.children) {
      const link = around ?? fields.findLast((field) => field.link)?.link;
      if (each.localName === "r") {
        const properties = firstNamed(each, "rPr");
        if (isOn(firstNamed(properties, "vanish"))) continue;
        const attributes = { ...lookOf(properties, style.block, link), ...(link ? { link } : {}) };
        for (const part of each.children) {
          if (part.localName === "t") add(part.textContent, attributes);
          else if (["fldChar", "instrText"].includes(part.localName)) takeField(part);
          else if (part.localName === "tab") add("\t", attributes);
          else if (part.localName === "noBreakHyphen") add("-", attributes);
          else if (part.localName === "cr" || (part.localName === "br" && !["page", "column"].includes(valueOf(part, "type")))) breaks();
          else if (["drawing", "pict", "object"].includes(part.localName)) await takePicture(part, link ? { link } : {});
          else if (part.localName === "AlternateContent") for (const drawing of firstNamed(part, "Choice")?.children ?? []) await takePicture(drawing, {});
        }
      } else if (each.localName === "hyperlink") {
        await takeInline(each, style, safeLink(targets.get(valueOf(each, "id")) ?? "") ?? link, breaks);
      } else if (["ins", "moveTo", "smartTag", "sdt", "sdtContent", "fldSimple", "customXml", "dir", "bdo"].includes(each.localName)) await takeInline(each, style, link, breaks);
    }
  };

  const cellSpan = (cell) => Math.min(60, Math.max(1, parseInt(valueOf(firstNamed(cell, "tcPr", "gridSpan")) ?? "1", 10) || 1));
  const takeTable = async (table) => {
    const rows = named(table, "tr").slice(0, 2000).map((row) => ({
      isHeader: isOn(firstNamed(row, "trPr", "tblHeader")),
      cells: named(row, "tc").flatMap((cell) => [cell, ...Array(cellSpan(cell) - 1).fill(null)]),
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
      } else if (each.localName === "tbl") {
        if (tablesToo) await takeTable(each);
        // A table in a cell gives its words to the cell.
        else for (const cell of [...each.getElementsByTagName("*")].filter((inner) => inner.localName === "tc")) if (!named(cell, "tbl").length) await takeBlocks(cell, false);
      } else if (["sdt", "sdtContent", "ins", "customXml"].includes(each.localName)) await takeBlocks(each, tablesToo);
    }
  };
  await takeBlocks(body);
  return paragraphs;
};

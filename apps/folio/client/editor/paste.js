// Text from other programs. What arrives is reduced to the few things
// Folio knows. Everything else in it is dropped, along with anything that
// could run.

const inlineTags = { B: "bold", STRONG: "bold", I: "italic", EM: "italic", U: "underline", INS: "underline", S: "strike", STRIKE: "strike", DEL: "strike", CODE: "code", KBD: "code", SAMP: "code", TT: "code" };
const headingTags = { H1: "h1", H2: "h2", H3: "h3", H4: "h3", H5: "h3", H6: "h3", BLOCKQUOTE: "quote", PRE: "code" };
const blockLevel = new Set(["P", "DIV", "UL", "OL", "LI", "TABLE", "TR", "SECTION", "ARTICLE", "HEADER", "FOOTER", "MAIN", "ASIDE", "FIGURE", "FIGCAPTION", "CAPTION", "HR", "DL", "DT", "DD", ...Object.keys(headingTags)]);
const ignoredTags = new Set(["SCRIPT", "STYLE", "TEMPLATE", "HEAD", "TITLE", "NOSCRIPT", "IFRAME", "OBJECT", "SVG", "MATH", "TEXTAREA", "SELECT", "BUTTON"]);

// The page's security policy keeps style attributes from taking effect, even in
// parsed text, so they are read by hand.
const scratch = document.createElement("span");
const styleOf = (element) => { scratch.style.cssText = element.getAttribute("style") ?? ""; return scratch.style; };

const inlineStyle = (element, now) => {
  const next = { ...now };
  const name = inlineTags[element.nodeName];
  if (name) next[name] = "on";
  const { fontWeight, fontStyle, textDecorationLine, textDecoration } = styleOf(element);
  // Google Docs wraps everything in a <b> that says it is not bold.
  if (fontWeight) { if (fontWeight === "bold" || parseInt(fontWeight, 10) >= 600) next.bold = "on"; else delete next.bold; }
  if (fontStyle) { if (fontStyle === "italic") next.italic = "on"; else delete next.italic; }
  const lines = `${textDecorationLine} ${textDecoration}`;
  if (lines.includes("underline") && element.nodeName !== "A") next.underline = "on";
  if (lines.includes("line-through")) next.strike = "on";
  if (element.nodeName === "A") { const address = safeLink(element.getAttribute("href") ?? ""); if (address) next.link = address; }
  for (const kind of ["color", "highlight"]) {
    const value = [...element.classList].find((each) => each.startsWith(`${kind}-`))?.slice(kind.length + 1);
    if (colours.includes(value)) next[kind] = value;
  }
  return next;
};

// A picture in pasted HTML. One from this document is used again as it is, and
// `source` is where to copy any other from.
const pictureRun = (element) => {
  const source = element.getAttribute("src") ?? "";
  const mark = element.dataset.image;
  const image = readImage(mark);
  const alt = cleanText(element.getAttribute("alt") ?? "").replaceAll("\n", " ").slice(0, 500);
  const width = chosenWidth(element.getAttribute("width") ?? "");
  const attributes = { ...(alt ? { alt } : {}), ...(width ? { width: String(width) } : {}) };
  if (image && source === `${documentPath()}/images/${image.hash}`) return { text: imageChar, attributes: { ...attributes, image: mark } };
  return source ? { text: imageChar, attributes, source } : null;
};

// The cells of a table in rows, with null where a wide or tall cell reaches.
const tableRows = (table) => {
  const rows = [];
  [...table.rows].slice(0, 2000).forEach((row, at) => {
    rows[at] ??= [];
    let column = 0;
    for (const cell of row.cells) {
      while (rows[at][column] !== undefined) column++;
      for (let down = 0; down < Math.min(cell.rowSpan || 1, table.rows.length - at, 100); down++) {
        rows[at + down] ??= [];
        for (let across = 0; across < Math.min(cell.colSpan, 60); across++) rows[at + down][column + across] = down || across ? null : cell;
      }
      column += Math.min(cell.colSpan, 60);
    }
  });
  return rows;
};

// The runs of a note, with its marks around them.
const noteRuns = (paragraphs, name, atEnd) => {
  const end = (side) => ({ text: imageChar, attributes: { note: `${name}/${side}` } });
  const written = paragraphs.filter((each) => each.runs.length);
  return [end(atEnd ? "end" : "open"), ...written.flatMap(({ runs }, index) => (index ? [{ text: noteBreak, attributes: {} }, ...runs] : runs)), end("close")];
};

// Other programs keep notes at the end, and link to them from their numbers.
// Bring each to its place. The names are those of Word, Google Docs and what the
// standard for books calls them, which pandoc and our own files use.
const bringNotes = (body) => {
  const spent = new Set();
  for (const link of body.querySelectorAll('a[href^="#"]')) {
    const name = link.getAttribute("href").slice(1);
    if (link.getAttribute("role") !== "doc-noteref" && !/^_?(?:ftn|ftnt|edn)\d+$/.test(name)) continue;
    const found = body.querySelector(`[id="${CSS.escape(name)}"], a[name="${CSS.escape(name)}"]`);
    const target = found?.closest('div[id^="ftn"], div[id^="edn"]') ?? found?.closest("li, p, aside, div");
    if (!target || target.contains(link)) continue;
    const note = body.ownerDocument.createElement("span");
    note.dataset.note = /^_?(?:edn|endnote)/.test(name) ? "end" : "";
    const copy = target.cloneNode(true);
    for (const back of copy.querySelectorAll('a[role="doc-backlink"], a.footnote-back, a[href^="#_ftnref"], a[href^="#_ednref"], a[href^="#ftnt_ref"]')) back.remove();
    note.append(...copy.childNodes);
    (link.closest("sup") ?? link).replaceWith(note);
    spent.add(target);
  }
  for (const target of spent) target.remove();
  for (const each of body.querySelectorAll('[role="doc-endnotes"], .footnotes')) if (spent.size && !each.querySelector("li, p")) each.remove();
};

// Parsed in a document of its own, where nothing runs and nothing loads.
const fromHtml = (html) => {
  let paragraphs = [];
  let tables = 0;
  let notes = 0;
  let inCell = false;
  let inNote = false;
  let runs = [];
  let style = {};
  const finish = (always) => {
    const last = runs[runs.length - 1];
    if (last && style.block !== "code") last.text = last.text.replace(/ +$/, "");
    if (runs.some((run) => run.text) || always) paragraphs.push({ runs: runs.filter((run) => run.text), style });
    runs = [];
  };
  const add = (raw, attributes, exact) => {
    let text = cleanText(raw);
    if (exact) {
      text.split("\n").forEach((line, index) => { if (index) finish(true); if (line) runs.push({ text: line, attributes }); });
      return;
    }
    text = text.replace(/[ \t\n]+/g, " ").replace(/\u00a0/g, " ");
    const before = runs[runs.length - 1]?.text;
    if (!before || before.endsWith(" ")) text = text.replace(/^ +/, "");
    if (text) runs.push({ text, attributes });
  };
  const walk = (node, attributes, exact, list, depth) => {
    if (node.nodeType === Node.TEXT_NODE) return add(node.data, attributes, exact);
    if (node.nodeType !== Node.ELEMENT_NODE || ignoredTags.has(node.nodeName.toUpperCase())) return;
    if ("noteEdge" in node.dataset) return;
    if ("note" in node.dataset && takeNote(node, attributes)) return;
    if (node.nodeName === "BR") return finish(true);
    if (node.nodeName === "IMG") { const picture = pictureRun(node); if (picture) runs.push({ ...picture, attributes: { ...attributes, ...picture.attributes } }); return; }
    if (node.nodeName === "TABLE" && !inCell && takeTable(node, attributes)) return;
    const isBlock = blockLevel.has(node.nodeName);
    const outer = style;
    if (isBlock) {
      finish(false);
      const block = headingTags[node.nodeName] ?? (node.nodeName === "LI" ? list ?? "bullet" : undefined);
      if (block) style = { block };
      if (node.nodeName === "LI" && depth > 1) style.indent = String(Math.min(depth - 1, 8));
      const align = styleOf(node).textAlign;
      if (["center", "right", "justify"].includes(align)) style = { ...style, align };
    }
    const isList = node.nodeName === "UL" || node.nodeName === "OL";
    const inside = inlineStyle(node, attributes);
    if (exact || node.nodeName === "PRE") delete inside.code;
    for (const child of node.childNodes) {
      walk(child, inside, exact || node.nodeName === "PRE", isList ? (node.nodeName === "OL" ? "number" : "bullet") : list, depth + (isList ? 1 : 0));
      if (node.nodeName === "TR" && child.nodeType === Node.ELEMENT_NODE && child.nextElementSibling) add(inCell ? " " : "\t", {}, !inCell);
    }
    if (isBlock) { finish(false); style = outer; }
  };
  // A note becomes runs with breaks of its own, whatever its paragraphs were.
  const takeNote = (node, attributes) => {
    if (inNote) return false;
    const outer = { paragraphs, runs, style, inCell };
    ({ paragraphs, runs, style, inCell } = { paragraphs: [], runs: [], style: {}, inCell: true });
    inNote = true;
    for (const child of node.childNodes) walk(child, attributes, false, null, 0);
    finish(false);
    inNote = false;
    const words = noteRuns(paragraphs, `p${notes++}`, node.dataset.note === "end");
    ({ paragraphs, runs, style, inCell } = outer);
    runs.push(...words);
    return true;
  };
  // Each cell becomes paragraphs that name it. The names are only for this one
  // paste, since Tables.elm gives every table that arrives new ones.
  const takeTable = (node, attributes) => {
    const rows = tableRows(node);
    const width = Math.max(0, ...rows.map((row) => row.length));
    // One cell is a page's layout, and thousands are a spreadsheet, which goes
    // in as lines with tabs.
    if (rows.length * width < 2 || width > maxColumns || rows.length * width > 2000) return false;
    finish(false);
    const outer = { paragraphs, style };
    const name = tables++;
    inCell = true;
    const made = [];
    const isHeader = rows[0].some(Boolean) && rows[0].every((cell) => !cell || cell.nodeName === "TH" || cell.closest("thead"));
    rows.forEach((row, at) => {
      for (let column = 0; column < width; column++) {
        paragraphs = [];
        style = {};
        if (row[column]) for (const child of row[column].childNodes) walk(child, inlineStyle(row[column], attributes), false, null, 0);
        finish(!paragraphs.length);
        const align = row[column] && styleOf(row[column]).textAlign;
        for (const each of paragraphs) {
          const runsHere = isHeader && at === 0 ? each.runs.map((run) => ({ ...run, attributes: { ...run.attributes, bold: undefined } })) : each.runs;
          made.push({ runs: runsHere, style: { ...(["center", "right"].includes(align) ? { align } : {}), ...each.style, cell: `p${name}/r${at}/c${String(column).padStart(2, "0")}`, ...(isHeader && at === 0 ? { head: "on" } : {}) } });
        }
      }
    });
    inCell = false;
    ({ paragraphs, style } = outer);
    paragraphs.push(...made);
    return true;
  };
  const { body } = new DOMParser().parseFromString(html, "text/html");
  bringNotes(body);
  walk(body, {}, false, null, 0);
  finish(false);
  return paragraphs;
};

// As Elm wants it: runs, with each line break carrying its paragraph's style.
const toRuns = (paragraphs) => {
  // What follows a table is outside it.
  const all = paragraphs[paragraphs.length - 1]?.style.cell ? [...paragraphs, { runs: [], style: {} }] : paragraphs;
  const defined = (attributes) => Object.fromEntries(Object.entries(attributes).filter(([, value]) => value !== undefined));
  return {
    runs: all.flatMap(({ runs, style }, index) => [...runs, ...(index < all.length - 1 ? [{ text: "\n", attributes: style }] : [])]).map((run) => ({ ...run, attributes: defined(run.attributes) })),
    ending: all[all.length - 1]?.style ?? {},
  };
};

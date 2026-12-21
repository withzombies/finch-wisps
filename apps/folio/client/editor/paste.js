// Text from and to other programs. What arrives is reduced to the few things
// Folio knows. Everything else in it is dropped, along with anything that
// could run.

const inlineTags = { B: "bold", STRONG: "bold", I: "italic", EM: "italic", U: "underline", INS: "underline", S: "strike", STRIKE: "strike", DEL: "strike", CODE: "code", KBD: "code", SAMP: "code", TT: "code" };
const headingTags = { H1: "h1", H2: "h2", H3: "h3", H4: "h3", H5: "h3", H6: "h3", BLOCKQUOTE: "quote", PRE: "code" };
const blockLevel = new Set(["P", "DIV", "UL", "OL", "LI", "TABLE", "TR", "SECTION", "ARTICLE", "HEADER", "FOOTER", "MAIN", "ASIDE", "FIGURE", "FIGCAPTION", "HR", "DL", "DT", "DD", ...Object.keys(headingTags)]);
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

// Parsed in a document of its own, where nothing runs and nothing loads.
const fromHtml = (html) => {
  const paragraphs = [];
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
    if (node.nodeName === "BR") return finish(true);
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
    if (node.nodeName === "PRE") delete inside.code;
    for (const child of node.childNodes) {
      walk(child, inside, exact || node.nodeName === "PRE", isList ? (node.nodeName === "OL" ? "number" : "bullet") : list, depth + (isList ? 1 : 0));
      if (node.nodeName === "TR" && child.nextSibling) add(" ", {}, false);
    }
    if (isBlock) { finish(false); style = outer; }
  };
  walk(new DOMParser().parseFromString(html, "text/html").body, {}, false, null, 0);
  finish(false);
  return paragraphs;
};

// As Elm wants it: runs, with each line break carrying its paragraph's style.
const toRuns = (paragraphs) => ({
  runs: paragraphs.flatMap(({ runs, style }, index) => [...runs, ...(index < paragraphs.length - 1 ? [{ text: "\n", attributes: style }] : [])]),
  ending: paragraphs[paragraphs.length - 1]?.style ?? {},
});


// Part of the document for the clipboard, as text and as plain clean HTML.
const toClipboard = (content, from, to) => {
  const lines = [];
  const html = [];
  const first = content.indexAt(from);
  const last = content.indexAt(to);
  for (let index = first; index <= last; index++) {
    const paragraph = content.paragraphs[index];
    let at = paragraph.start;
    let text = "";
    const holder = document.createElement("div");
    for (const run of paragraph.runs) {
      const size = scalarCount(run.text);
      const part = run.text.slice(unitsFor(run.text, Math.max(0, from - at)), unitsFor(run.text, Math.max(0, to - at)));
      at += size;
      if (!part) continue;
      text += part;
      const attributes = Object.fromEntries(Object.entries(run.attributes).filter(([name]) => !/^(comment|suggest-\w+):/.test(name)));
      holder.append(makeRun({ text: part, attributes, key: "" }).node);
    }
    lines.push(text);
    const { block, align } = paragraph.style;
    const inside = holder.innerHTML || "<br>";
    const wrapped = block === "bullet" ? `<ul><li>${inside}</li></ul>` : block === "number" ? `<ol><li>${inside}</li></ol>`
      : `<${blockTags[block] ?? "p"}${["center", "right", "justify"].includes(align) ? ` style="text-align:${align}"` : ""}>${inside}</${blockTags[block] ?? "p"}>`;
    html.push(first === last ? holder.innerHTML : wrapped);
  }
  return { text: lines.join("\n"), html: html.join("").replaceAll("</ul><ul>", "").replaceAll("</ol><ol>", "") };
};

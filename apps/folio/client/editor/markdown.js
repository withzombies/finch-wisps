// Markdown as HTML, in the dialect that most editors write. What comes out is
// pasted like any other HTML, and paste.js keeps only what Folio knows, so tags
// in the text may stay as they are.

const plainHtml = (text) => text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;");

// What stands inside a paragraph. Whatever must not be read again is set aside
// and put back at the end.
// The notes of the text being read, by name, and which were mentioned.
let markdownNotes = new Map();
let citedNotes = [];
// A number that links to the note, as bringNotes in paste.js expects. A note
// within a note is left as it was written.
let inNote = false;
// Our own exports name endnotes so, as Markdown has only one kind.
const noteId = (name) => `${/^end-\d+$/.test(name) ? "endnote" : "note"}-markdown-${citedNotes.indexOf(name)}`;
const noteLink = (name) => {
  if (!citedNotes.includes(name)) citedNotes.push(name);
  return `<a role="doc-noteref" href="#${noteId(name)}"></a>`;
};

const markdownInline = (source) => {
  const kept = [];
  const keep = (html, raw = html) => `\u0000${kept.push({ html, raw }) - 1}\u0000`;
  const restore = (text, form) => {
    let whole = text;
    while (/\u0000\d+\u0000/.test(whole)) whole = whole.replace(/\u0000(\d+)\u0000/g, (_, index) => kept[index][form]);
    return whole;
  };
  let text = source.replaceAll("\u0000", "").replace(
    /\\([!-/:-@[-`{-~])|(?<!`)(`+)(?!`)([^]*?[^`])\2(?!`)|<((?:https?:|mailto:)[^\s<>]*)>|<\/?[a-zA-Z][^<>]*>|<!--[^]*?-->| {2,}\n|\\\n/g,
    (whole, escaped, ticks, code, address) => {
      if (escaped) return keep(plainHtml(escaped), escaped);
      if (ticks) return keep(`<code>${plainHtml(/^ .*[^ ].* $/.test(code) ? code.slice(1, -1) : code)}</code>`, whole);
      if (address) return keep(`<a href="${plainHtml(address)}">${plainHtml(address)}</a>`, whole);
      return keep(whole.endsWith("\n") ? "<br>" : whole);
    },
  );
  text = text.replace(/\[\^([^\]\s\u0000]+)\](?!\()/g, (whole, name) => (markdownNotes.has(name) && !inNote ? keep(noteLink(name)) : whole));
  const target = (address) => plainHtml(restore(address.replace(/^<(.*)>$/, "$1"), "raw"));
  const place = String.raw`\(\s*(<[^<>\n]*>|(?:[^\s()]|\([^\s()]*\))*)(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)`;
  // `<address>` in a link was set aside above when it looked like a tag.
  text = text.replace(new RegExp(String.raw`!\[([^\]]*)\]${place}`, "g"), (_, words, address) => keep(`<img alt="${plainHtml(restore(words, "raw"))}" src="${target(unwrapped(address, kept))}">`));
  text = text.replace(new RegExp(String.raw`\[((?:[^[\]]|\[[^\]]*\])*)\]${place}`, "g"), (_, words, address) => `${keep(`<a href="${target(unwrapped(address, kept))}">`)}${words}${keep("</a>")}`);
  text = text.replaceAll("<", "&lt;");
  for (const [pattern, tags] of [
    [/\*\*\*(?=\S)([^]*?\S)\*\*\*/g, ["strong", "em"]], [/\*\*(?=\S)([^]*?\S)\*\*/g, ["strong"]], [/(?<![\p{L}\p{N}_])__(?=\S)([^]*?\S)__(?![\p{L}\p{N}_])/gu, ["strong"]],
    [/~~(?=\S)([^]*?\S)~~/g, ["s"]], [/\*(?=\S)([^]*?\S)\*/g, ["em"]], [/(?<![\p{L}\p{N}_])_(?=\S)([^]*?\S)_(?![\p{L}\p{N}_])/gu, ["em"]],
  ]) text = text.replace(pattern, (_, inside) => `${tags.map((tag) => `<${tag}>`).join("")}${inside}${tags.reverse().map((tag) => `</${tag}>`).join("")}`);
  return restore(text, "html");
};

// An address in angle brackets, which the first pass took for a link.
const unwrapped = (address, kept) => {
  const found = /^\u0000(\d+)\u0000$/.exec(address);
  return found ? kept[found[1]].raw.replace(/^<(.*)>$/, "$1") : address;
};

const itemStart = /^( {0,3})([-*+]|\d{1,9}[.)])(?: +|$)/;
const ruleLine = /^ {0,3}([-*_])(?: *\1){2,} *$/;
const tableRule = /^ *\|? *:?-+:? *(?:\| *:?-+:? *)*\|? *$/;
const opensBlock = (line) => /^ {0,3}(?:#{1,6}(?: |$)|>|```|~~~)/.test(line) || ruleLine.test(line) || (itemStart.test(line) && !/^ {0,3}(?:0*[2-9]|\d{2,})[.)]/.test(line));

const tableCells = (line) => line.trim().replace(/^\|/, "").replace(/(?<!\\)\|$/, "").split(/(?<!\\)\|/).map((cell) => cell.trim().replaceAll("\\|", "|"));

const markdownTable = (head, rule, rows) => {
  const sides = tableCells(rule).map((cell) => (/^:-+:$/.test(cell) ? "center" : /-:$/.test(cell) ? "right" : ""));
  const row = (line, tag) => {
    const cells = tableCells(line);
    return `<tr>${sides.map((side, index) => `<${tag}${side ? ` style="text-align: ${side}"` : ""}>${markdownInline(cells[index] ?? "")}</${tag}>`).join("")}</tr>`;
  };
  // A table without a header has one with nothing in it.
  return `<table>${tableCells(head).some(Boolean) ? row(head, "th") : ""}${rows.map((line) => row(line, "td")).join("")}</table>`;
};

const markdownBlocks = (lines, depth = 0) => {
  const html = [];
  let at = 0;
  const isBlank = (line) => !line?.trim();
  while (at < lines.length) {
    const line = lines[at];
    if (isBlank(line)) { at++; continue; }
    const fence = /^( {0,3})(`{3,}|~{3,})/.exec(line);
    if (fence) {
      const end = new RegExp(`^ {0,3}${fence[2][0]}{${fence[2].length},} *$`);
      const inside = [];
      while (++at < lines.length && !end.test(lines[at])) inside.push(lines[at].replace(new RegExp(`^ {0,${fence[1].length}}`), ""));
      at++;
      html.push(`<pre>${plainHtml(inside.join("\n"))}</pre>`);
      continue;
    }
    const heading = /^ {0,3}(#{1,6})(?: +(.*?))?(?: +#+)? *$/.exec(line);
    if (heading) { html.push(`<h${heading[1].length}>${markdownInline(heading[2] ?? "")}</h${heading[1].length}>`); at++; continue; }
    if (ruleLine.test(line)) { html.push("<hr>"); at++; continue; }
    if (/^ {0,3}>/.test(line) && depth < 20) {
      const inside = [];
      while (at < lines.length && !isBlank(lines[at]) && (/^ {0,3}>/.test(lines[at]) || !opensBlock(lines[at]))) inside.push(lines[at++].replace(/^ {0,3}> ?/, ""));
      html.push(`<blockquote>${markdownBlocks(inside, depth + 1)}</blockquote>`);
      continue;
    }
    if (itemStart.test(line) && depth < 20) {
      const isNumber = /\d/.test(itemStart.exec(line)[2]);
      const items = [];
      while (at < lines.length) {
        const start = !ruleLine.test(lines[at]) && itemStart.exec(lines[at]);
        if (!start || /\d/.test(start[2]) !== isNumber) break;
        const width = Math.min(start[0].length, start[1].length + start[2].length + 4);
        const inside = [lines[at++].slice(width)];
        const reach = new RegExp(`^ {${start[1].length + 2},}`);
        while (at < lines.length) {
          if (isBlank(lines[at])) { if (!reach.test(lines[at + 1] ?? "")) break; } else if (!reach.test(lines[at]) && (opensBlock(lines[at]) || itemStart.test(lines[at]) || isBlank(lines[at - 1]))) break;
          inside.push(lines[at++].replace(new RegExp(`^ {0,${width}}`), ""));
        }
        items.push(`<li>${markdownBlocks(inside, depth + 1)}</li>`);
        while (isBlank(lines[at]) && at < lines.length && itemStart.test(lines[at + 1] ?? "")) at++;
      }
      html.push(isNumber ? `<ol>${items.join("")}</ol>` : `<ul>${items.join("")}</ul>`);
      continue;
    }
    if (line.includes("|") && lines[at + 1]?.includes("-") && tableRule.test(lines[at + 1]) && tableCells(line).length === tableCells(lines[at + 1]).length) {
      const [head, rule] = [line, lines[at + 1]];
      const rows = [];
      for (at += 2; at < lines.length && !isBlank(lines[at]) && lines[at].includes("|"); at++) rows.push(lines[at]);
      html.push(markdownTable(head, rule, rows));
      continue;
    }
    if (/^ {4}/.test(line)) {
      const inside = [];
      while (at < lines.length && (/^ {4}/.test(lines[at]) || (isBlank(lines[at]) && /^ {4}/.test(lines[at + 1] ?? "")))) inside.push(lines[at++].slice(4));
      html.push(`<pre>${plainHtml(inside.join("\n"))}</pre>`);
      continue;
    }
    const words = [lines[at++].trimStart()];
    let level = 0;
    while (at < lines.length && !isBlank(lines[at])) {
      const under = /^ {0,3}(=+|-+) *$/.exec(lines[at]);
      if (under) { level = under[1][0] === "=" ? 1 : 2; at++; break; }
      if (opensBlock(lines[at])) break;
      words.push(lines[at++].trimStart());
    }
    html.push(level ? `<h${level}>${markdownInline(words.join("\n").trimEnd())}</h${level}>` : `<p>${markdownInline(words.join("\n").trimEnd())}</p>`);
  }
  return html.join("");
};

// Take the notes out of the lines: `[^name]: text`, and what is indented below.
const withoutNotes = (lines) => {
  const rest = [];
  let fence = null;
  for (let at = 0; at < lines.length; at++) {
    const mark = /^ {0,3}(`{3,}|~{3,})/.exec(lines[at])?.[1];
    if (mark) fence = fence ? (mark[0] === fence[0] && mark.length >= fence.length ? null : fence) : mark;
    const note = !fence && !mark && /^ {0,3}\[\^([^\]\s]+)\]:(.*)$/.exec(lines[at]);
    if (!note || markdownNotes.has(note[1])) { rest.push(lines[at]); continue; }
    const inside = [note[2].trim()];
    while (at + 1 < lines.length) {
      const next = lines[at + 1];
      const goesOn = next.trim() ? /^ {4}/.test(next) || (lines[at].trim() && !opensBlock(next) && !/^ {0,3}\[\^[^\]\s]+\]:/.test(next)) : /^ {4}/.test(lines.slice(at + 1).find((each) => each.trim()) ?? "");
      if (!goesOn) break;
      inside.push(next.replace(/^ {1,4}/, ""));
      at++;
    }
    markdownNotes.set(note[1], inside);
    rest.push("");
  }
  return rest;
};

// A note that nothing mentions still has words, so its number goes to the end.
const markdownWithNotes = (lines) => {
  markdownNotes = new Map();
  citedNotes = [];
  const html = markdownBlocks(withoutNotes(lines));
  const others = [...markdownNotes.keys()].filter((name) => !citedNotes.includes(name)).map((name) => `<p>${noteLink(name)}</p>`);
  inNote = true;
  const notes = citedNotes.map((name) => `<li id="${noteId(name)}">${markdownBlocks(markdownNotes.get(name))}</li>`);
  inNote = false;
  return html + others.join("") + (notes.length ? `<section role="doc-endnotes"><ol>${notes.join("")}</ol></section>` : "");
};

const markdownToHtml = (text) => markdownWithNotes(text.replace(/^\ufeff/, "").replace(/\r\n?/g, "\n").replace(/^---\n[^]*?\n(?:---|\.\.\.)\n/, "").replaceAll("\t", "    ").split("\n"));

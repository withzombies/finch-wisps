// Part of the document for the clipboard, as text and as plain clean HTML.

// One paragraph's text and HTML between two positions.
const copyParagraph = (paragraph, from, to) => {
  let at = paragraph.start;
  let text = "";
  const holder = document.createElement("div");
  for (const run of paragraph.runs) {
    const part = isWhole(run) ? (from <= at && at + run.size <= to ? run.text : "") : run.text.slice(unitsFor(run.text, Math.max(0, from - at)), unitsFor(run.text, Math.max(0, to - at)));
    at += run.size;
    if (!part || run.end) continue;
    if (run.note) {
      // In brackets for other programs. Ours takes the brackets off again.
      const { text: words, inside } = copyParagraph(run.note, run.note.start, run.note.start + run.note.size);
      text += ` [${words}]`;
      const note = document.createElement("span");
      note.dataset.note = run.note.style.atEnd ? "end" : "";
      note.innerHTML = `<span data-note-edge> [</span>${inside}<span data-note-edge>]</span>`;
      holder.append(note);
      continue;
    }
    text += run.image ? run.attributes.alt ?? "" : run.isBreak ? "\n" : part;
    const attributes = Object.fromEntries(Object.entries(run.attributes).filter(([name]) => !/^(comment|suggest-\w+):/.test(name)));
    holder.append(makeRun({ ...run, text: part, attributes, key: "" }).node);
  }
  return { text, inside: holder.innerHTML };
};

const wrapParagraph = ({ style: { block, align } }, inside) => {
  const content = inside || "<br>";
  if (block === "bullet") return `<ul><li>${content}</li></ul>`;
  if (block === "number") return `<ol><li>${content}</li></ol>`;
  const tag = blockTags[block] ?? "p";
  return `<${tag}${["center", "right", "justify"].includes(align) ? ` style="text-align:${align}"` : ""}>${content}</${tag}>`;
};

const joinLists = (html) => html.replaceAll("</ul><ul>", "").replaceAll("</ol><ol>", "");

const copyCells = (rows, header, from, to) => {
  const lines = [];
  const html = rows.map((row, index) => {
    const tag = header && index === 0 ? "th" : "td";
    const cells = row.map((cell) => {
      const parts = cell.paragraphs.map((paragraph) => ({ paragraph, ...copyParagraph(paragraph, from, to) }));
      return { text: parts.map((part) => part.text).join(" "), html: joinLists(parts.map((part) => wrapParagraph(part.paragraph, part.inside)).join("")) };
    });
    lines.push(cells.map((cell) => cell.text.replaceAll("\t", " ")).join("\t"));
    return `<tr>${cells.map((cell) => `<${tag}>${cell.html}</${tag}>`).join("")}</tr>`;
  });
  return { text: lines.join("\n"), html: `<table>${html.join("")}</table>` };
};

const toClipboard = (content, from, to) => {
  const note = content.noteAt(from);
  if (note && note === content.noteAt(to)) { const { text, inside } = copyParagraph(note, from, to); return { text, html: inside }; }
  const picked = pickedCells(content, from, to);
  if (picked.length) {
    const { block, row } = placeInTable(content, from);
    return copyCells(picked, block.header && row === 0, 0, content.size);
  }
  const touches = (paragraph) => paragraph.start <= to && paragraph.start + paragraph.size >= from;
  const inCell = placeInTable(content, from)?.block === placeInTable(content, to)?.block && placeInTable(content, from);
  const blocks = (inCell ? inCell.block.cells[inCell.at].paragraphs : content.blocks).filter((block) => paragraphsOf(block).some(touches));
  const parts = blocks.map((block) => {
    if (block.table) {
      const rows = block.rows.filter((row) => row.cells.some((cell) => cell.paragraphs.some(touches)));
      return copyCells(rows.map((row) => row.cells), block.header && rows[0] === block.rows[0], from, to);
    }
    const { text, inside } = copyParagraph(block, from, to);
    return { text, html: blocks.length === 1 ? inside : wrapParagraph(block, inside) };
  });
  return { text: parts.map((part) => part.text).join("\n"), html: joinLists(parts.map((part) => part.html).join("")) };
};

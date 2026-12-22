// Footnotes and endnotes. The words of a note stand in the text where its number shows,
// between two marks. The page shows the number there, as one thing that is as
// long as the whole note, and the words in lists at the end. So a paragraph has
// two measures: characters of the document, and characters on the page. The rule
// for which marks go together is in src/model/layout.finch, and Notes.elm follows it.

const noteEnd = (value) => {
  const found = /^([a-z0-9-]{1,40})\/(open|end|close)$/.exec(value ?? "");
  return found && { name: found[1], opens: found[2] !== "close", atEnd: found[2] === "end" };
};

// The runs of a paragraph with each note as one run, and the notes. A note is
// like a paragraph: it has a place, a size and runs. A mark on its own is there
// but shows nothing.
const foldNotes = (runs, start) => {
  if (!runs.some((run) => run.end)) return { runs, notes: [] };
  const shown = [];
  const notes = [];
  let open = null;
  let at = start;
  for (const run of runs) {
    const { end } = run;
    if (end?.opens) { open = { ...end, index: shown.length, at }; shown.push(run); }
    else if (end && open?.name === end.name) {
      const [first, ...inside] = shown.splice(open.index);
      const note = { start: open.at + 1, size: at - open.at - 1, runs: inside.flatMap(partLines), style: { note: true, atEnd: open.atEnd }, element: null, nodes: [] };
      const attributes = { ...first.attributes, ...commentsIn(inside) };
      shown.push({ text: imageChar, size: at + 1 - open.at, key: `note ${JSON.stringify(attributes)}`, attributes, note });
      notes.push(note);
      open = null;
    } else shown.push(run);
    at += run.size;
  }
  return { runs: shown, notes };
};

// The paragraphs of a note are parted by a character of their own, which is
// drawn as a <br>.
const noteBreak = "\u2028";
const partLines = (run) => (run.text.includes(noteBreak)
  ? run.text.split(/(\u2028)/).filter(Boolean).map((text) => (text === noteBreak ? { text, size: 1, key: `break ${run.key}`, attributes: run.attributes, isBreak: true } : { ...run, text, size: scalarCount(text) }))
  : [run]);

// Endnotes have small Roman numerals, as in Word.
const roman = (number) => [[1000, "m"], [900, "cm"], [500, "d"], [400, "cd"], [100, "c"], [90, "xc"], [50, "l"], [40, "xl"], [10, "x"], [9, "ix"], [5, "v"], [4, "iv"], [1, "i"]]
  .reduce(([left, text], [value, letters]) => [left % value, text + letters.repeat(left / value)], [number, ""])[1];

// A comment on the words of a note can be seen at its number as well.
const commentsIn = (runs) => Object.fromEntries(runs.flatMap((run) => Object.entries(run.attributes)).filter(([name]) => name.startsWith("comment:")));

const isWhole = (run) => Boolean(run.image || run.note || run.end || run.isBreak);

// From one measure to the other, counted from the start of a paragraph.
const toPage = (paragraph, offset) => {
  let shown = 0;
  let left = offset;
  for (const run of paragraph.runs) {
    if (left <= 0) break;
    shown += isWhole(run) ? 1 : Math.min(left, run.size);
    left -= run.size;
  }
  return shown;
};
const toDocument = (paragraph, offset) => {
  let size = 0;
  let left = offset;
  for (const run of paragraph.runs) {
    if (left <= 0) break;
    size += isWhole(run) ? run.size : Math.min(left, run.size);
    left -= isWhole(run) ? 1 : run.size;
  }
  return size;
};
const pageSize = (paragraph) => paragraph.runs.reduce((sum, run) => sum + (isWhole(run) ? 1 : run.size), 0);

const makeNoteMark = ({ note, size, isBreak }) => {
  if (isBreak) return Object.assign(document.createElement("br"), { atom: true, size });
  const mark = document.createElement(note ? "sup" : "span");
  mark.className = note ? "note-mark" : "stray";
  mark.atom = true;
  mark.size = size;
  // Otherwise browsers take the caret after it for the one before it.
  mark.contentEditable = "false";
  if (note) mark.setAttribute("role", "doc-noteref");
  return mark;
};

// Numbers follow the order on the page, so any edit may change them. They are
// drawn by the style sheet, which keeps them out of the text.
const numberNotes = (content) => {
  for (const { note, run, holder } of content.notes) {
    const mark = holder.nodes[holder.runs.indexOf(run)]?.text;
    if (!mark) continue;
    mark.size = run.size;
    mark.dataset.number = note.style.number;
    mark.setAttribute("aria-label", `${note.style.atEnd ? "Endnote" : "Footnote"} ${note.style.number}`);
    mark.title = note.runs.map((each) => each.text).join("").replaceAll(imageChar, "").replaceAll(noteBreak, " ").slice(0, 300);
  }
};

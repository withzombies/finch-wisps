// Footnotes. The words of a note stand in the text where its number shows,
// between two marks. The page shows the number there, as one thing that is as
// long as the whole note, and the words in a list at the end. So a paragraph has
// two measures: characters of the document, and characters on the page. The rule
// for which marks go together is in src/layout.finch, and Notes.elm follows it.

const noteEnd = (value) => {
  const found = /^([a-z0-9-]{1,40})\/(open|close)$/.exec(value ?? "");
  return found && { name: found[1], opens: found[2] === "open" };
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
    if (end?.opens) { open = { index: shown.length, name: end.name, at }; shown.push(run); }
    else if (end && open?.name === end.name) {
      const [first, ...inside] = shown.splice(open.index);
      const note = { start: open.at + 1, size: at - open.at - 1, runs: inside, style: { note: true }, element: null, nodes: [] };
      const attributes = { ...first.attributes, ...commentsIn(inside) };
      shown.push({ text: imageChar, size: at + 1 - open.at, key: `note ${JSON.stringify(attributes)}`, attributes, note });
      notes.push(note);
      open = null;
    } else shown.push(run);
    at += run.size;
  }
  return { runs: shown, notes };
};

// A comment on the words of a note can be seen at its number as well.
const commentsIn = (runs) => Object.fromEntries(runs.flatMap((run) => Object.entries(run.attributes)).filter(([name]) => name.startsWith("comment:")));

const isWhole = (run) => Boolean(run.image || run.note || run.end);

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

const makeNoteMark = ({ note, size }) => {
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
    mark.setAttribute("aria-label", `Note ${note.style.number}`);
    mark.title = note.runs.map((each) => each.text).join("").replaceAll(imageChar, "").slice(0, 300);
  }
};

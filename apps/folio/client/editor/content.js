// A document as the page shows it: paragraphs of runs, and where each
// character came from. Everything here is arithmetic on values from Elm.
//
// The files in this directory are joined by build.sh into one script, in the
// order it lists them, so they share these names without imports.

// Positions count Unicode scalars, as everywhere else in Folio. JavaScript
// strings count UTF-16 units, so every crossing goes through these three.
const scalarCount = (text) => {
  let count = text.length;
  if (/[\ud800-\udbff]/.test(text)) for (const _ of text.matchAll(/[\ud800-\udbff][\udc00-\udfff]/g)) count--;
  return count;
};
const unitsFor = (text, scalars) => {
  if (!/[\ud800-\udbff]/.test(text)) return Math.min(scalars, text.length);
  let units = 0;
  for (const char of text) { if (scalars-- <= 0) break; units += char.length; }
  return units;
};
// Text on its way to Elm: one kind of line break, no stray halves of a pair
// and no control characters.
const cleanText = (text) => text.replace(/\r\n?|[\u2028\u2029]/g, "\n")
  .replace(/[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g, "")
  .replace(/[\u0000-\u0008\u000b-\u001f\u007f\ufffc]/g, "");

// The character that stands for a picture, and what its `image` attribute says.
const imageChar = "\ufffc";
const readImage = (value) => {
  const found = /^([0-9a-f]{64})-(\d{1,5})x(\d{1,5})$/.exec(value ?? "");
  const [width, height] = [Number(found?.[2]), Number(found?.[3])];
  return found && width >= 1 && height >= 1 && width <= 12000 && height <= 12000 ? { hash: found[1], width, height } : null;
};
const chosenWidth = (value) => (/^\d{2,4}$/.test(value ?? "") && value >= 16 && value <= 4000 ? Number(value) : null);

// Other people write the document, so an address is checked each time it is
// drawn, whatever the document says.
const safeLink = (address) => {
  try {
    const url = new URL(address);
    return ["http:", "https:", "mailto:"].includes(url.protocol) ? url.href : null;
  } catch { return null; }
};

// The suggestions about some text, by what they propose: { insert, delete,
// format }, each a list of names. Undefined when there are none.
const suggestionsIn = (attributes) => {
  let found;
  for (const name of Object.keys(attributes)) {
    const [, kind, suggestion] = /^suggest-(insert|delete|format):(.+)$/.exec(name) ?? [];
    if (kind) ((found ??= {})[kind] ??= []).push(suggestion);
  }
  return found;
};

const colours = ["red", "orange", "green", "blue", "purple", "gray"];

// `content` is { revision, pieces, ending, gone, placed }. `gone` has the keys
// of the records about removed rows and columns. A piece is { site,
// counter, size, text, attributes }: neighbouring characters by one site that
// look the same, numbered on from `counter`.
class Content {
  constructor(raw) {
    const { revision, pieces, ending, gone, placed } = raw;
    this.raw = raw;
    this.revision = revision;
    this.placed = placed;
    this.pieces = pieces;
    this.paragraphs = [];
    let runs = [];
    let start = 0;
    let size = 0;
    const add = (text, key, attributes) => {
      if (!text) return;
      const length = scalarCount(text);
      size += length;
      const last = runs[runs.length - 1];
      const image = text.includes(imageChar) && readImage(attributes.image);
      const end = !image && text.includes(imageChar) && noteEnd(attributes.note);
      // Each picture and each end of a note is a run of its own.
      if (image || end) for (const part of text.split(/(\ufffc)/)) { if (part) runs.push(part === imageChar ? { text: part, size: 1, key: `whole ${key}`, attributes, image, end } : { text: part, size: scalarCount(part), key, attributes }); }
      else if (last && last.key === key) { last.text += text; last.size += length; }
      else runs.push({ text, size: length, key, attributes });
    };
    const end = (attributes) => {
      const style = { block: attributes.block, align: attributes.align, indent: attributes.indent, cell: attributes.cell, head: attributes.head, suggested: suggestionsIn(attributes), restyled: attributes["change:restyled"], gone: attributes.gone };
      const folded = foldNotes(runs, start);
      this.paragraphs.push({ start, size, runs: folded.runs, notes: folded.notes, style, key: keyOf(style, folded.runs), element: null, nodes: [] });
      start += size + 1;
      size = 0;
      runs = [];
    };
    for (const { text, attributes } of pieces) {
      const key = JSON.stringify(attributes);
      const lines = text.split("\n");
      lines.forEach((line, index) => { add(line, key, attributes); if (index < lines.length - 1) end(attributes); });
    }
    end({ ...ending, cell: undefined, head: undefined, gone: undefined });
    this.size = start - 1;
    this.blocks = layOut(this.paragraphs, new Set(gone));
    this.drawn = inLists(this.blocks);
    // In the order of the page.
    this.visible = this.blocks.flatMap(paragraphsOf);
    this.notes = this.visible.flatMap((holder) => holder.runs.filter((run) => run.note).map((run) => ({ note: run.note, run, holder })));
    const kinds = [["Footnotes", false], ["Endnotes", true]].map(([title, atEnd]) => [title, this.notes.filter(({ note }) => note.style.atEnd === atEnd)]);
    this.notes = kinds.flatMap(([, found]) => found);
    for (const [title, found] of kinds) {
      if (!found.length) continue;
      const paragraphs = found.map(({ note }) => note);
      paragraphs.forEach((note, index) => { note.style.number = note.style.atEnd ? roman(index + 1) : String(index + 1); note.key = keyOf(note.style, note.runs); });
      this.drawn.push({ list: true, notes: title, paragraphs, key: paragraphs.map((each) => `\u0004${each.key}`).join(""), element: null });
      this.visible = [...this.visible, ...paragraphs];
    }
  }

  // The index of the paragraph holding a position.
  indexAt(position) {
    let low = 0;
    let high = this.paragraphs.length - 1;
    while (low < high) {
      const middle = (low + high + 1) >> 1;
      if (this.paragraphs[middle].start <= position) low = middle; else high = middle - 1;
    }
    return low;
  }

  // The note a position is in, or null.
  noteAt(position) {
    return this.paragraphs[this.indexAt(position)].notes.find((note) => note.start <= position && position <= note.start + note.size) ?? null;
  }

  // The note or else the paragraph that a position is in.
  holderAt(position) { return this.noteAt(position) ?? this.paragraphs[this.indexAt(position)]; }

  // The nearest place at or beyond `position` whose next character, in the
  // direction of `step`, is not already proposed for removal.
  pastRemovals(position, step) {
    for (;;) {
      const paragraph = this.holderAt(position);
      const edge = step < 0 ? paragraph.start : paragraph.start + paragraph.size;
      let next = position;
      if (position === edge) {
        // The line break before this paragraph belongs to the one it ends.
        const ended = step < 0 ? this.paragraphs[this.indexAt(position) - 1] : paragraph;
        if (!paragraph.style.note && ended?.style.suggested?.delete && position + step <= this.size) next = position + step;
      } else {
        let at = paragraph.start;
        for (const { size, attributes } of paragraph.runs) {
          const end = at + size;
          const inside = step < 0 ? at < position && position <= end : at <= position && position < end;
          if (inside && suggestionsIn(attributes)?.delete) next = step < 0 ? at : end;
          at = end;
        }
      }
      if (next === position) return position;
      position = next;
    }
  }

  // Where each site's characters are now, for `follow`.
  extents() {
    if (this.sites) return this.sites;
    this.sites = new Map();
    let at = 0;
    for (const { site, counter, size } of this.pieces) {
      if (!this.sites.has(site)) this.sites.set(site, []);
      this.sites.get(site).push({ counter, size, at });
      at += size;
    }
    for (const list of this.sites.values()) list.sort((a, b) => a.counter - b.counter);
    return this.sites;
  }

  // Where a place in this document is in a later one: after the same character,
  // or after the nearest one before it that is still there.
  follow(position, later) {
    const sites = later.extents();
    let at = this.size;
    for (let index = this.pieces.length - 1; index >= 0; index--) {
      const { site, counter, size } = this.pieces[index];
      at -= size;
      if (at >= position) continue;
      const last = counter + Math.min(size, position - at) - 1;
      const extents = sites.get(site) ?? [];
      let low = 0;
      let high = extents.length;
      while (low < high) { const middle = (low + high) >> 1; if (extents[middle].counter <= last) low = middle + 1; else high = middle; }
      const found = extents[low - 1];
      if (!found) continue;
      const nearest = Math.min(last, found.counter + found.size - 1);
      if (nearest >= counter) return found.at + nearest - found.counter + 1;
    }
    return 0;
  }
}

const keyOf = (style, runs) => JSON.stringify(style) + runs.map((run) => `\u0001${run.key}\u0002${run.text}`).join("");

// As on the page, where a picture or a note is one character.
const paragraphText = (paragraph) => paragraph.runs.map((run) => run.text).join("");

// The one replacement that turns `before` into `after`. It starts no later than
// `from`, where the caret was, so that a repeated letter is counted as typed
// where it was typed.
const spliceBetween = (before, after, from) => {
  const a = [...before];
  const b = [...after];
  const most = Math.min(a.length, b.length, from);
  let start = 0;
  while (start < most && a[start] === b[start]) start++;
  let end = 0;
  while (end < Math.min(a.length, b.length) - start && a[a.length - 1 - end] === b[b.length - 1 - end]) end++;
  return { from: start, to: a.length - end, text: b.slice(start, b.length - end).join("") };
};

const segmenter = globalThis.Intl?.Segmenter ? new Intl.Segmenter() : null;
// The scalars in the visible character just before or just after a place.
const characterBefore = (text) => {
  if (!text) return 0;
  const tail = text.slice(-64);
  const parts = segmenter ? [...segmenter.segment(tail)].map((part) => part.segment) : [...tail];
  return scalarCount(parts[parts.length - 1]);
};
const characterAfter = (text) => {
  if (!text) return 0;
  const head = text.slice(0, 64);
  return scalarCount(segmenter ? segmenter.segment(head)[Symbol.iterator]().next().value.segment : [...head][0]);
};

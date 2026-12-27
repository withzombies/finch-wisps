// The page of text. Elm owns the document. This element owns the caret, turns
// keys and gestures into intents, and draws what comes back.
//
// Each intent names the revision on screen, because Elm may already hold newer
// text that is not drawn yet. Elm draws before `dispatchEvent` returns, so the
// page is up to date by the time the next key arrives.

const isMac = /Mac|iPhone|iPad/.test(navigator.platform);

class FolioEditor extends HTMLElement {
  constructor() {
    super();
    this.root = document.createElement("div");
    this.root.className = "text";
    this.root.setAttribute("aria-label", "Document text");
    this.root.dataset.placeholder = "Start writing";
    this.root.spellcheck = true;
    this.shown = null;
    this.waiting = null;
    this.selection = null;
    this.reported = {};
    this.serial = 0;
    this.composing = false;
    this.kind = "read";
    // Sees only changes the browser made by itself, because drawing empties it.
    this.observer = new MutationObserver((records) => this.spoil(records));
    this.spoiled = new Set();
    this.scrambled = false;
    this.leaving = false;
    // Whether the text has the focus within the page, also while the window has not.
    this.inside = false;
    this.picked = [];
    this.uploads = new Uploads(this);
    this.spoken = document.createElement("div");
    this.spoken.className = "hidden";
    this.spoken.setAttribute("aria-live", "polite");
    for (const name of ["beforeinput", "keydown", "compositionstart", "compositionend", "paste", "copy", "cut", "click", "focus", "blur", "dragstart", "dragover", "drop"]) {
      this.root.addEventListener(name, (event) => this[`on${name}`](event));
    }
    this.onselection = () => this.readSelection();
    this.onkeyboard = () => { if (document.activeElement === this.root && this.selection && this.shown) this.keepInView(); };
  }

  connectedCallback() {
    if (!this.root.isConnected) this.append(this.root, this.uploads.list, this.spoken);
    document.addEventListener("selectionchange", this.onselection);
    globalThis.visualViewport?.addEventListener("resize", this.onkeyboard);
    this.observer.observe(this.root, { childList: true, characterData: true, subtree: true });
  }

  disconnectedCallback() {
    document.removeEventListener("selectionchange", this.onselection);
    globalThis.visualViewport?.removeEventListener("resize", this.onkeyboard);
    this.observer.disconnect();
  }

  // "edit", "suggest" or "read". Elm decides what an intent becomes, so
  // suggesting differs here only in where deleting starts from.
  set mode(kind) {
    this.kind = kind;
    const { root } = this;
    root.contentEditable = kind === "read" ? "false" : "true";
    root.setAttribute("role", kind === "read" ? "document" : "textbox");
    if (kind === "read") root.removeAttribute("aria-multiline"); else root.setAttribute("aria-multiline", "true");
    root.setAttribute("aria-label", kind === "suggest" ? "Document text. Your changes are suggestions." : "Document text");
    if (kind === "read") root.removeAttribute("aria-description"); else root.setAttribute("aria-description", "In a table, Tab goes to the next cell. Press Escape and then Tab to leave the text.");
    root.tabIndex = 0;
    this.takeWaiting();
  }

  set content(raw) {
    if (this.shown && raw.revision === this.shown.revision) return this.takeWaiting();
    const next = new Content(raw);
    if (this.composing) this.waiting = next; else this.show(next);
  }

  show(next) {
    this.waiting = null;
    const old = this.shown;
    const focused = document.activeElement === this.root;
    if (focused) this.readSelection(true);
    const moved = next.placed && next.placed.serial !== this.serial;
    if (moved) {
      this.serial = next.placed.serial;
      this.selection = { anchor: next.placed.anchor, head: next.placed.head };
    } else if (this.selection && old) {
      this.selection = { anchor: old.follow(this.selection.anchor, next), head: old.follow(this.selection.head, next) };
    }
    if (old) this.uploads.follow(old, next);
    // A table or list that lost a part is drawn afresh.
    if (this.scrambled) for (const block of old.drawn) if (block.table || block.list) this.spoiled.add(block);
    drawBlocks(this.root, old?.drawn ?? [], next.drawn, this.spoiled);
    if (this.scrambled) restoreOrder(this.root, next);
    numberNotes(next);
    this.spoiled.clear();
    this.scrambled = false;
    this.shown = next;
    this.root.classList.toggle("empty", next.size === 0 && !next.paragraphs[0].style.block);
    this.observer.takeRecords();
    this.markPicked();
    if (focused) this.placeSelection();
    if (focused && moved) this.keepInView();
    // Not now: Elm may be in the middle of drawing.
    queueMicrotask(() => this.report());
    this.ondraw?.();
    this.takeWaiting();
  }

  // A file that was chosen for this new document. It waits for Elm to say what
  // this person may do, which is not known while the document is loading.
  takeWaiting() {
    if (!importWaiting) return;
    queueMicrotask(() => {
      if (!importWaiting || this.kind === "read" || !this.shown || !this.isConnected) return;
      const file = importWaiting;
      importWaiting = null;
      if (this.shown.size) return;
      this.focusText();
      this.uploads.addDocument(file, { from: 0, to: 0 });
    });
  }

  // --- The selection

  readSelection(quietly) {
    // Without the focus nobody is choosing anything here. When what is selected
    // gets drawn again, WebKit moves the selection by itself.
    if (!this.shown || this.composing || document.activeElement !== this.root) return;
    this.inside = true;
    const selection = getSelection();
    if (!selection.rangeCount || !this.root.contains(selection.anchorNode) || !this.root.contains(selection.focusNode)) return;
    const anchor = positionOf(this.root, this.shown, selection.anchorNode, selection.anchorOffset);
    const head = positionOf(this.root, this.shown, selection.focusNode, selection.focusOffset);
    if (anchor === null || head === null) return quietly || this.fillCell();
    this.selection = this.withinOne(anchor, head);
    this.markPicked();
    if (!quietly) this.report();
  }

  // The notes are drawn at the end, but their words stand elsewhere. So a
  // selection from the text into them goes to the end of the text, which is also
  // what selecting everything means, and one that began in a note stays there.
  withinOne(anchor, head) {
    const [from, to] = [this.shown.noteAt(anchor), this.shown.noteAt(head)];
    if (from === to) return { anchor, head };
    if (!from) return { anchor, head: this.shown.size };
    const all = this.shown.notes.map(({ note }) => note);
    return { anchor, head: !to || all.indexOf(to) < all.indexOf(from) ? from.start : from.start + from.size };
  }

  goTo(position) {
    this.selection = { anchor: position, head: position };
    if (document.activeElement === this.root) this.placeSelection(); else this.focusText();
    this.markPicked();
    this.keepInView();
    this.report();
  }

  // Make the cell that the caret is in, when no one has written there yet. False
  // when nothing can be written there.
  fillCell() {
    const { focusNode, isCollapsed } = getSelection();
    const blank = isCollapsed && (focusNode?.closest ? focusNode : focusNode?.parentElement)?.closest("[data-cell]");
    const block = blank && this.shown.blocks.find((each) => each.table && each.element.contains(blank));
    if (block && this.kind !== "read") this.makeCell(block, blank.dataset.cell);
    return !block || this.kind !== "read";
  }

  // The position says which table, since one that was cut in two has its name twice.
  makeCell(block, address) {
    const { start } = block.paragraphs[0];
    this.intend("fill-cell", { from: start, to: start }, { value: address });
  }

  // Tell Elm which revision is on screen and what is selected in it.
  report() {
    if (this.composing) return;
    const now = { revision: this.shown.revision, ...this.selection };
    const { reported } = this;
    if (now.revision === reported.revision && now.anchor === reported.anchor && now.head === reported.head) return;
    this.reported = now;
    this.ondraw?.();
    this.dispatchEvent(new CustomEvent("select-text", { detail: now }));
  }

  // Colour the cells that are selected. The browser's own colouring would run
  // through every cell in between.
  markPicked() {
    const { from, to } = this.range();
    const cells = pickedCells(this.shown, from, to).flat().map((cell) => cell.element);
    for (const element of this.picked) if (!cells.includes(element)) element.classList.remove("picked");
    for (const element of cells) element.classList.add("picked");
    this.picked = cells;
    this.root.classList.toggle("picking", cells.length > 0);
  }

  // The picture that is selected by itself, if one is.
  pickedImage() {
    const { from, to } = this.range();
    if (!this.selection || to - from !== 1) return null;
    const paragraph = this.shown.holderAt(from);
    let at = paragraph.start;
    for (const [index, run] of paragraph.runs.entries()) {
      if (at === from && run.image) return paragraph.nodes[index]?.text ?? null;
      at += run.size;
    }
    return null;
  }

  placeSelection() {
    if (!this.selection) return;
    const place = [...pointAt(this.shown, this.selection.anchor), ...pointAt(this.shown, this.selection.head)];
    const now = getSelection();
    if (now.anchorNode === place[0] && now.anchorOffset === place[1] && now.focusNode === place[2] && now.focusOffset === place[3]) return;
    now.setBaseAndExtent(...place);
  }

  range() {
    const { anchor, head } = this.selection ?? { anchor: this.shown.size, head: this.shown.size };
    return { from: Math.min(anchor, head), to: Math.max(anchor, head) };
  }

  // Bring the caret out from under the toolbar or the edge of the window.
  keepInView() {
    const box = caretBox(this.shown, this.selection.head);
    // An on-screen keyboard covers part of the page without resizing it.
    const seen = globalThis.visualViewport ?? { offsetTop: 0, height: innerHeight };
    const top = Math.max(document.querySelector(".tools")?.getBoundingClientRect().bottom ?? 0, seen.offsetTop) + 16;
    const bottom = seen.offsetTop + seen.height - 32;
    if (box.top < top) scrollBy(0, box.top - top);
    else if (box.bottom > bottom) scrollBy(0, box.bottom - bottom);
  }

  // Back to where the caret was. In a text that has the focus already, that is where it is
  // now, and it may have moved since we last heard of it.
  focusText() {
    if (document.activeElement === this.root && this.root.contains(getSelection().focusNode)) return this.readSelection();
    // Without the focus of the window, no blur told us that the text lost its own.
    this.inside = false;
    this.root.focus({ preventScroll: true });
    this.placeSelection();
  }

  onfocus() {
    // Only the window came back, which leaves the caret alone. It may have moved
    // since we last heard of it.
    if (this.inside) return this.readSelection();
    // Coming back by keyboard or button returns to where the caret was. A
    // click sets its own place just after this.
    this.inside = true;
    if (this.selection && this.shown) this.placeSelection();
  }

  onblur() { this.inside = document.activeElement === this.root; }

  // --- Intents

  intend(kind, { from, to }, more) {
    if (this.kind === "read" || !this.shown) return;
    this.dispatchEvent(new CustomEvent("intent", { bubbles: true, detail: { kind, from, to, revision: this.shown.revision, time: performance.now(), ...more } }));
  }

  // Put something in where it was meant to go. The caret comes along only if it
  // is still there.
  insertAt(at, pasted) {
    if (this.kind === "read" || !this.shown) return false;
    const { from, to } = this.range();
    this.intend(from === at && to === at ? "paste" : "drop", { from: at, to: at }, pasted);
    return true;
  }

  // Begin the conversations of a file on the words that were just put in at `at`,
  // after `more` that had to go before them. A table that went into the cells of
  // another did not arrive in one piece, so there the words are looked for.
  addRemarks(remarks, runs, at, more) {
    const start = at + Math.max(0, more);
    const shown = [...this.shown.pieces.map((each) => each.text).join("")];
    const given = [...runs.map((run) => run.text).join("")];
    const isWhole = given.every((char, index) => shown[start + index] === char);
    const after = isWhole ? "" : shown.slice(at).join("");
    const placed = remarks.map(({ from, to, messages, resolved }) => {
      if (isWhole) return { from: start + from, to: start + to, messages, resolved };
      const words = given.slice(from, to).join("");
      const found = after.indexOf(words);
      const first = found < 0 ? Math.min(at, shown.length - 1) : at + scalarCount(after.slice(0, found));
      return { from: first, to: first + (found < 0 ? 1 : to - from), messages, resolved };
    });
    this.intend("remark", { from: at, to: at }, { remarks: placed });
  }

  chooseImages() { this.uploads.choose(); }

  chooseDocument() { this.uploads.chooseDocument(); }

  // Go to the next or the previous cell, or on to a new row after the last.
  moveCell(step) {
    const here = placeInTable(this.shown, this.selection?.head ?? 0);
    const { block, at } = here;
    const next = block.cells[at + step];
    const missing = next ? !next.paragraphs.length : true;
    if (missing && (this.kind === "read" || (!next && step < 0))) return;
    if (!next) this.intend("next-row", this.range());
    else if (!next.paragraphs.length) this.makeCell(block, next.address);
    else {
      const last = next.paragraphs[next.paragraphs.length - 1];
      const position = last.start + last.size;
      this.selection = { anchor: position, head: position };
      this.markPicked();
      this.placeSelection();
      this.keepInView();
      this.report();
    }
    const now = placeInTable(this.shown, this.selection.head);
    if (now) this.spoken.textContent = `Row ${now.row + 1} of ${now.block.rows.length}, column ${now.column + 1} of ${now.block.rows[0].cells.length}`;
  }

  ask(name) { this.dispatchEvent(new CustomEvent("ask", { detail: { name } })); }

  onbeforeinput(event) {
    const { inputType } = event;
    // The browser must be left alone while it composes a character. What it did
    // is read back when it has finished.
    if (event.isComposing || /Composition/.test(inputType) || !event.cancelable) return;
    event.preventDefault();
    if (this.kind === "read" || !this.fillCell()) return;
    this.readSelection(true);
    const range = this.range();
    const target = event.getTargetRanges?.()[0];
    const aimed = target && this.positions(target);
    let text = event.data ?? event.dataTransfer?.getData("text/plain") ?? "";
    // Firefox can deliver a character beyond the first 65,536 in two halves.
    if (/[\ud800-\udbff]$/.test(text)) { this.half = text; return; }
    if (/^[\udc00-\udfff]/.test(text)) text = (this.half ?? "") + text;
    this.half = null;
    if (/^insert(Text|ReplacementText|FromYank|Transpose)$/.test(inputType)) {
      // Corrections name the word they replace, which is not the selection.
      const clean = cleanText(text);
      if (clean) this.intend("insert", inputType === "insertText" && !aimed ? range : aimed ?? range, { text: clean });
    } else if (inputType === "insertParagraph" || inputType === "insertLineBreak") {
      const note = this.shown.noteAt(range.from);
      // As in a list, Enter on an empty last line leaves the note.
      const isDone = note && range.from === range.to && range.to === note.start + note.size && (!note.size || note.runs[note.runs.length - 1].isBreak);
      if (!isDone) return this.intend("split", range);
      if (note.size) this.intend("remove", { from: range.to - 1, to: range.to });
      const left = this.shown.noteAt(note.start);
      if (left) this.goTo(left.start + left.size + 1);
    } else if (inputType.startsWith("delete")) {
      this.erase(inputType, range, aimed);
    } else if (inputType === "historyUndo" || inputType === "historyRedo") {
      this.ask(inputType === "historyUndo" ? "undo" : "redo");
    } else {
      const format = { formatBold: "bold", formatItalic: "italic", formatUnderline: "underline", formatStrikeThrough: "strike" }[inputType];
      if (format) this.intend("toggle", range, { value: format });
    }
  }

  positions({ startContainer, startOffset, endContainer, endOffset }) {
    if (!this.root.contains(startContainer) || !this.root.contains(endContainer)) return null;
    const from = positionOf(this.root, this.shown, startContainer, startOffset);
    const to = positionOf(this.root, this.shown, endContainer, endOffset);
    return from === null || to === null ? null : { from: Math.min(from, to), to: Math.max(from, to) };
  }

  erase(inputType, range, aimed) {
    if (range.to > range.from) return this.intend("remove", range);
    // Text proposed for removal is still there, so step over it.
    const back = /Backward/.test(inputType);
    const suggesting = this.kind === "suggest";
    const at = suggesting ? this.shown.pastRemovals(range.from, back ? -1 : 1) : range.from;
    const ahead = suggesting ? "remove-forward" : "remove";
    const paragraph = this.shown.holderAt(at);
    const text = paragraphText(paragraph);
    const here = toPage(paragraph, at - paragraph.start);
    const split = unitsFor(text, here);
    if (paragraph.style.note) {
      // Deleting in an empty note removes it, and otherwise its ends hold.
      if (!paragraph.size) return this.intend("remove", { from: at - 1, to: at + 1 });
      if (at === (back ? paragraph.start : paragraph.start + paragraph.size)) return;
      if (aimed) aimed = { from: Math.max(aimed.from, paragraph.start), to: Math.min(aimed.to, paragraph.start + paragraph.size) };
    }
    if (back) {
      if (at === paragraph.start) return this.intend("backspace", { from: Math.max(0, at - 1), to: at });
      if (/Content/.test(inputType) || !aimed || aimed.from >= at) return this.intend("backspace", { from: paragraph.start + toDocument(paragraph, here - characterBefore(text.slice(0, split))), to: at });
      return this.intend("remove", { from: aimed.from, to: at });
    }
    if (at === paragraph.start + paragraph.size) return this.intend(ahead, { from: at, to: Math.min(this.shown.size, at + 1) });
    if (/Content/.test(inputType) || !aimed || aimed.to <= at) return this.intend(ahead, { from: at, to: paragraph.start + toDocument(paragraph, here + characterAfter(text.slice(split))) });
    this.intend(ahead, { from: at, to: aimed.to });
  }

  onkeydown(event) {
    if (event.isComposing || this.composing) return;
    const mod = isMac ? event.metaKey : event.ctrlKey;
    const done = (act) => { event.preventDefault(); this.readSelection(true); act(); };
    const key = event.key.toLowerCase();
    if (event.key === "Escape") { this.leaving = true; return; }
    if (event.key === "Tab" && this.leaving) return;
    if (event.key !== "Shift") this.leaving = false;
    if (event.key === "Tab" && this.kind !== "read") {
      this.readSelection(true);
      if (this.shown.noteAt(this.range().from)) return;
      if (placeInTable(this.shown, this.range().from)) return done(() => this.moveCell(event.shiftKey ? -1 : 1));
      const { block, indent } = this.shown.paragraphs[this.shown.indexAt(this.range().from)].style;
      // Elsewhere Tab leaves the text, so nobody is trapped in it.
      if (block === "bullet" || block === "number" || indent) done(() => this.intend("indent", this.range(), { value: event.shiftKey ? -1 : 1 }));
      return;
    }
    if (/^Arrow(Left|Right)$/.test(event.key) && !event.metaKey && !event.ctrlKey && !event.altKey) return this.stepOver(event);
    if (!mod) return;
    if (event.altKey) {
      const digit = /^Digit([0-3])$/.exec(event.code)?.[1];
      if (digit) done(() => this.intend("block", this.range(), { value: digit === "0" ? null : `h${digit}` }));
      else if (event.code === "KeyM") done(() => this.ask("comment"));
      else if (event.code === "KeyF" && this.kind !== "read") done(() => this.addNote("note"));
      // Word has these keys too. On a Mac the system takes the other one.
      else if (event.code === (isMac ? "KeyE" : "KeyD") && this.kind !== "read") done(() => this.addNote("endnote"));
      return;
    }
    const inline = event.shiftKey ? { x: "strike" }[key] : { b: "bold", i: "italic", u: "underline", e: "code" }[key];
    const block = event.shiftKey && { Digit7: "number", Digit8: "bullet", Digit9: "quote" }[event.code];
    if (inline) done(() => this.intend("toggle", this.range(), { value: inline }));
    else if (block) done(() => this.intend("toggle-block", this.range(), { value: block }));
    else if (key === "a" && !event.shiftKey) done(() => this.selectAll());
    else if (key === "z") done(() => this.ask(event.shiftKey ? "redo" : "undo"));
    else if (key === "y" && !isMac) done(() => this.ask("redo"));
    else if (key === "k" && !event.shiftKey) done(() => { this.report(); this.ask("link"); });
    else if (key === "s") done(() => {});
  }

  // WebKit goes past the place on the far side of a number, so step over numbers
  // here in every browser.
  stepOver(event) {
    this.readSelection(true);
    if (!this.selection) return;
    const { anchor, head } = this.selection;
    if (!event.shiftKey && anchor !== head) return;
    const holder = this.shown.holderAt(head);
    if (!holder.element) return;
    const isForward = (event.key === "ArrowRight") === (getComputedStyle(holder.element).direction !== "rtl");
    let at = holder.start;
    for (const run of holder.runs) {
      const end = at + run.size;
      if (run.note && head === (isForward ? at : end)) {
        event.preventDefault();
        const next = isForward ? end : at;
        this.selection = { anchor: event.shiftKey ? anchor : next, head: next };
        this.placeSelection();
        this.markPicked();
        this.keepInView();
        this.report();
        return;
      }
      at = end;
    }
  }

  // Everything in the note that the caret is in, or else the whole text.
  selectAll() {
    const note = this.selection && this.shown.noteAt(this.selection.head);
    this.selection = note ? { anchor: note.start, head: note.start + note.size } : { anchor: 0, head: this.shown.size };
    this.placeSelection();
    this.markPicked();
    this.report();
  }

  addNote(kind) {
    this.intend(kind, this.range());
    this.keepInView();
  }

  // --- Composition, and anything else the browser does to the text itself

  oncompositionstart() {
    this.readSelection(true);
    this.composing = true;
  }

  oncompositionend() {
    this.composing = false;
    this.spoil(this.observer.takeRecords(), true);
  }

  // Note which paragraphs the browser touched, then make sense of the result.
  spoil(records, ended) {
    for (const { target, addedNodes, removedNodes } of records) {
      let node = target;
      while (node && node !== this.root && !node.paragraph) node = node.parentNode;
      // Between paragraphs only elements can have come or gone.
      if (!node?.paragraph) this.scrambled = true;
      for (const each of [node, ...addedNodes, ...removedNodes]) if (each?.paragraph) this.spoiled.add(each.paragraph);
    }
    if (this.composing || !(ended || records.length)) return;
    this.reconcile();
  }

  // Every line that is on the page now, whether we drew it or the browser did.
  lines(inside = this.root) {
    return [...inside.children].flatMap((element) => (element.role === "list" ? this.lines(element) : !element.paragraph && element.querySelector("td, th")
      ? [...element.querySelectorAll("td, th")].flatMap((cell) => (cell.dataset.cell ? [] : this.lines(cell)))
      : [countable(element).map(textOf).join("").replaceAll("\n", "")]));
  }

  // Work out the edit from what is on the page now. This is the only place the
  // DOM is read for its text.
  reconcile() {
    const { visible } = this.shown;
    // Positions in the text on the page, which leaves out removed rows.
    const starts = [];
    let size = 0;
    for (const paragraph of visible) { starts.push(size); size += pageSize(paragraph) + 1; }
    const caret = this.range().from;
    const here = Math.max(0, visible.indexOf(this.shown.holderAt(caret)));
    const place = (offset) => {
      let index = starts.length - 1;
      while (index > 0 && starts[index] > offset) index--;
      return visible[index].start + toDocument(visible[index], offset - starts[index]);
    };
    const splice = spliceBetween(visible.map(paragraphText).join("\n"), this.lines().join("\n"), starts[here] + toPage(visible[here], Math.max(0, caret - visible[here].start)));
    const from = place(splice.from);
    const to = Math.max(from, place(splice.to));
    const waiting = this.waiting;
    if (splice.from !== splice.to || splice.text) {
      const clean = cleanText(splice.text);
      if (clean) this.intend("insert", { from, to }, { text: clean }); else this.intend("remove", { from, to });
    }
    if (waiting && waiting.revision > this.shown.revision) this.show(waiting);
    // Nothing came back, so put the page as it was.
    if (this.spoiled.size || this.scrambled) this.show(new Content(this.shown.raw));
    this.readSelection();
  }

  // --- The clipboard, dragging and links

  onpaste(event) {
    event.preventDefault();
    if (this.kind === "read" || !this.fillCell()) return;
    this.readSelection(true);
    this.take(event.clipboardData, this.range());
  }

  take(data, range) {
    const html = data.getData("text/html");
    const paragraphs = html ? fromHtml(html) : [];
    const pasted = toRuns(paragraphs);
    const files = [...data.files].filter((file) => file.type.startsWith("image/"));
    // Copying a picture gives both the file and some HTML around its address.
    const written = [...data.files].filter((file) => fileKind(file.name));
    if (written.length && !files.length) { for (const file of written) this.uploads.addDocument(file, range); return; }
    const isPicture = files.length && !pasted.runs.some((run) => (run.text !== imageChar || run.attributes.image) && run.text.trim());
    if (isPicture || pasted.runs.some((run) => run.source)) {
      if (isPicture) this.uploads.addFiles(files, range); else this.uploads.addText(pasted, range);
    } else if (paragraphs.length) this.intend("paste", range, pasted);
    else {
      const text = cleanText(data.getData("text/plain"));
      if (text) this.intend("insert", range, { text });
      else if (data.files.length) this.uploads.tell("Folio can add pictures, Word documents (.docx), web pages, Markdown and plain text.");
    }
  }

  oncopy(event) {
    this.readSelection(true);
    const { from, to } = this.range();
    if (from === to) return;
    event.preventDefault();
    const { text, html } = toClipboard(this.shown, from, to);
    event.clipboardData.setData("text/plain", text);
    event.clipboardData.setData("text/html", html);
  }

  oncut(event) {
    this.oncopy(event);
    if (this.range().from !== this.range().to) this.intend("remove", this.range());
  }

  // Moving text by dragging would be a deletion and an insertion at places
  // named before either happened, so only dropping from elsewhere is offered.
  ondragstart(event) { event.preventDefault(); }

  ondragover(event) { if (this.kind !== "read") event.preventDefault(); }

  ondrop(event) {
    event.preventDefault();
    const place = document.caretPositionFromPoint?.(event.clientX, event.clientY);
    const range = document.caretRangeFromPoint?.(event.clientX, event.clientY);
    const node = place?.offsetNode ?? range?.startContainer;
    const at = node && positionOf(this.root, this.shown, node, place?.offset ?? range.startOffset);
    if (typeof at === "number") this.take(event.dataTransfer, { from: at, to: at });
  }

  onclick(event) {
    const mark = event.target.atom && this.shown.notes.find(({ holder, run }) => holder.nodes[holder.runs.indexOf(run)]?.text === event.target);
    if (mark && getSelection().isCollapsed) return this.goTo(mark.note.start + mark.note.size);
    // The number before a note leads back to its place in the text.
    const { paragraph: noted } = event.target;
    if (noted?.style?.note && event.offsetX < parseFloat(getComputedStyle(event.target).paddingLeft) && getSelection().isCollapsed) return this.goTo(noted.start + noted.size + 1);
    const paragraph = event.target.localName === "img" && this.kind !== "read" && event.target.parentNode;
    if (paragraph) {
      const index = [...paragraph.childNodes].indexOf(event.target);
      getSelection().setBaseAndExtent(paragraph, index, paragraph, index + 1);
      if (this.kind === "edit") return event.preventDefault();
    }
    const link = event.target.closest("a");
    if (link) {
      event.preventDefault();
      if (this.kind === "read" || event.metaKey || event.ctrlKey) open(link.href, "_blank", "noopener,noreferrer");
      return;
    }
    const anchor = event.target.closest(".anchor.open");
    const suggested = event.target.closest(".text .suggested");
    // Of a suggestion and a comment, the one drawn closer to the words.
    if (suggested && !(anchor && suggested.contains(anchor)) && getSelection().isCollapsed) {
      this.dispatchEvent(new CustomEvent("press-comment", { detail: { thread: JSON.parse(suggested.dataset.suggestions)[0] } }));
    } else if (anchor && getSelection().isCollapsed) {
      const open = JSON.parse(anchor.dataset.threads).filter((thread) => this.openThreads?.has(thread));
      this.dispatchEvent(new CustomEvent("press-comment", { detail: { thread: open[open.length - 1] } }));
    }
  }
}
customElements.define("folio-editor", FolioEditor);

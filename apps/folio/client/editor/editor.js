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
    for (const name of ["beforeinput", "keydown", "compositionstart", "compositionend", "paste", "copy", "cut", "click", "focus", "dragstart", "dragover", "drop"]) {
      this.root.addEventListener(name, (event) => this[`on${name}`](event));
    }
    this.onselection = () => this.readSelection();
  }

  connectedCallback() {
    if (!this.root.isConnected) this.append(this.root);
    document.addEventListener("selectionchange", this.onselection);
    this.observer.observe(this.root, { childList: true, characterData: true, subtree: true });
  }

  disconnectedCallback() {
    document.removeEventListener("selectionchange", this.onselection);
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
    root.tabIndex = 0;
  }

  set content(raw) {
    if (this.shown && raw.revision === this.shown.revision) return;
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
    drawContent(this.root, old, next, this.spoiled);
    if (this.scrambled) restoreOrder(this.root, next);
    this.spoiled.clear();
    this.scrambled = false;
    this.shown = next;
    this.root.classList.toggle("empty", next.size === 0 && !next.paragraphs[0].style.block);
    this.observer.takeRecords();
    if (focused) this.placeSelection();
    if (focused && moved) this.keepInView();
    // Not now: Elm may be in the middle of drawing.
    queueMicrotask(() => this.report());
    this.ondraw?.();
  }

  // --- The selection

  readSelection(quietly) {
    if (!this.shown || this.composing) return;
    const selection = getSelection();
    if (!selection.rangeCount || !this.root.contains(selection.anchorNode) || !this.root.contains(selection.focusNode)) return;
    const anchor = positionOf(this.root, this.shown, selection.anchorNode, selection.anchorOffset);
    const head = positionOf(this.root, this.shown, selection.focusNode, selection.focusOffset);
    if (anchor === null || head === null) return;
    this.selection = { anchor, head };
    if (!quietly) this.report();
  }

  // Tell Elm which revision is on screen and what is selected in it.
  report() {
    if (this.composing) return;
    const now = { revision: this.shown.revision, ...this.selection };
    const { reported } = this;
    if (now.revision === reported.revision && now.anchor === reported.anchor && now.head === reported.head) return;
    this.reported = now;
    this.dispatchEvent(new CustomEvent("select-text", { detail: now }));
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
    const top = (document.querySelector(".tools")?.getBoundingClientRect().bottom ?? 0) + 16;
    const bottom = (globalThis.visualViewport?.height ?? innerHeight) - 32;
    if (box.top < top) scrollBy(0, box.top - top);
    else if (box.bottom > bottom) scrollBy(0, box.bottom - bottom);
  }

  focusText() {
    this.root.focus({ preventScroll: true });
    this.placeSelection();
  }

  onfocus() {
    // Coming back by keyboard or button returns to where the caret was. A
    // click sets its own place just after this.
    if (this.selection && this.shown) this.placeSelection();
  }

  // --- Intents

  intend(kind, { from, to }, more) {
    if (this.kind === "read" || !this.shown) return;
    this.dispatchEvent(new CustomEvent("intent", { bubbles: true, detail: { kind, from, to, revision: this.shown.revision, time: performance.now(), ...more } }));
  }

  ask(name) { this.dispatchEvent(new CustomEvent("ask", { detail: { name } })); }

  onbeforeinput(event) {
    const { inputType } = event;
    // The browser must be left alone while it composes a character. What it did
    // is read back when it has finished.
    if (event.isComposing || /Composition/.test(inputType) || !event.cancelable) return;
    event.preventDefault();
    if (this.kind === "read") return;
    this.readSelection(true);
    const range = this.range();
    const target = event.getTargetRanges?.()[0];
    const aimed = target && this.positions(target);
    const text = event.data ?? event.dataTransfer?.getData("text/plain") ?? "";
    if (/^insert(Text|ReplacementText|FromYank|Transpose)$/.test(inputType)) {
      // Corrections name the word they replace, which is not the selection.
      const clean = cleanText(text);
      if (clean) this.intend("insert", inputType === "insertText" && !aimed ? range : aimed ?? range, { text: clean });
    } else if (inputType === "insertParagraph" || inputType === "insertLineBreak") {
      this.intend("split", range);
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
    const paragraph = this.shown.paragraphs[this.shown.indexAt(at)];
    const text = paragraphText(paragraph);
    const split = unitsFor(text, at - paragraph.start);
    if (back) {
      if (at === paragraph.start) return this.intend("backspace", { from: Math.max(0, at - 1), to: at });
      if (/Content/.test(inputType) || !aimed || aimed.from >= at) return this.intend("backspace", { from: at - characterBefore(text.slice(0, split)), to: at });
      return this.intend("remove", { from: aimed.from, to: at });
    }
    if (at === paragraph.start + paragraph.size) return this.intend(ahead, { from: at, to: Math.min(this.shown.size, at + 1) });
    if (/Content/.test(inputType) || !aimed || aimed.to <= at) return this.intend(ahead, { from: at, to: at + characterAfter(text.slice(split)) });
    this.intend(ahead, { from: at, to: aimed.to });
  }

  onkeydown(event) {
    if (event.isComposing || this.composing) return;
    const mod = isMac ? event.metaKey : event.ctrlKey;
    const done = (act) => { event.preventDefault(); this.readSelection(true); act(); };
    const key = event.key.toLowerCase();
    if (event.key === "Tab" && this.kind !== "read") {
      const { block, indent } = this.shown.paragraphs[this.shown.indexAt(this.range().from)].style;
      // Elsewhere Tab leaves the text, so nobody is trapped in it.
      if (block === "bullet" || block === "number" || indent) done(() => this.intend("indent", this.range(), { value: event.shiftKey ? -1 : 1 }));
      return;
    }
    if (!mod) return;
    if (event.altKey) {
      const digit = /^Digit([0-3])$/.exec(event.code)?.[1];
      if (digit) done(() => this.intend("block", this.range(), { value: digit === "0" ? null : `h${digit}` }));
      else if (event.code === "KeyM") done(() => this.ask("comment"));
      return;
    }
    const inline = event.shiftKey ? { x: "strike" }[key] : { b: "bold", i: "italic", u: "underline", e: "code" }[key];
    const block = event.shiftKey && { Digit7: "number", Digit8: "bullet", Digit9: "quote" }[event.code];
    if (inline) done(() => this.intend("toggle", this.range(), { value: inline }));
    else if (block) done(() => this.intend("toggle-block", this.range(), { value: block }));
    else if (key === "z") done(() => this.ask(event.shiftKey ? "redo" : "undo"));
    else if (key === "y" && !isMac) done(() => this.ask("redo"));
    else if (key === "k" && !event.shiftKey) done(() => { this.report(); this.ask("link"); });
    else if (key === "s") done(() => {});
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
      if (target === this.root) this.scrambled = true;
      let node = target;
      while (node && node.parentNode && node.parentNode !== this.root) node = node.parentNode;
      for (const each of [node, ...addedNodes, ...removedNodes]) if (each?.paragraph) this.spoiled.add(each.paragraph);
    }
    if (this.composing || !(ended || records.length)) return;
    this.reconcile();
  }

  // Work out the edit from what is on the page now. This is the only place the
  // DOM is read for its text.
  reconcile() {
    const lines = [...this.root.childNodes].map((node) => node.textContent.replaceAll("\n", ""));
    const { from, to, text } = spliceBetween(this.shown.text(), lines.join("\n"), this.range().from);
    const waiting = this.waiting;
    if (from !== to || text) {
      const clean = cleanText(text);
      if (clean) this.intend("insert", { from, to }, { text: clean }); else this.intend("remove", { from, to });
    }
    if (waiting && waiting.revision > this.shown.revision) this.show(waiting);
    // Nothing came back, so put the page as it was.
    if (this.spoiled.size || this.scrambled) this.redraw();
    this.readSelection();
  }

  redraw() {
    const { shown } = this;
    const again = Object.assign(Object.create(Content.prototype), shown, { paragraphs: shown.paragraphs.map((each) => ({ ...each, nodes: [] })) });
    this.show(again);
  }

  // --- The clipboard, dragging and links

  onpaste(event) {
    event.preventDefault();
    this.readSelection(true);
    this.take(event.clipboardData, this.range());
  }

  take(data, range) {
    const html = data.getData("text/html");
    const paragraphs = html ? fromHtml(html) : [];
    if (paragraphs.length) this.intend("paste", range, toRuns(paragraphs));
    else {
      const text = cleanText(data.getData("text/plain"));
      if (text) this.intend("insert", range, { text });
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

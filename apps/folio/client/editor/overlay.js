// Other people's carets and the marks for open comments, laid over the editor
// that comes just before this element. `state` is { peers,
// threads, active, suggesters }, where suggesters names people by site.

class FolioOverlay extends HTMLElement {
  connectedCallback() {
    this.resized = new ResizeObserver(() => this.paint());
    this.editor = this.previousElementSibling;
    this.editor.ondraw = () => this.paint();
    this.resized.observe(this.editor);
    this.paint();
  }

  disconnectedCallback() { this.resized.disconnect(); }

  set state(value) {
    const key = JSON.stringify(value);
    if (key === this.key) return;
    this.key = key;
    this.value = value;
    this.paint();
  }

  // At most once a frame, however many edits arrive.
  paint() {
    if (this.planned || !this.isConnected) return;
    this.planned = true;
    requestAnimationFrame(() => { this.planned = false; if (this.isConnected && this.value && this.editor.shown && !this.editor.composing) this.draw(); });
  }

  draw() {
    const { peers, threads, active, suggesters } = this.value;
    const open = new Set(threads);
    this.editor.openThreads = open;
    for (const anchor of this.editor.root.querySelectorAll(".anchor")) {
      const here = JSON.parse(anchor.dataset.threads);
      anchor.classList.toggle("open", here.some((thread) => open.has(thread)));
      anchor.classList.toggle("active", here.includes(active));
    }
    for (const each of this.editor.root.querySelectorAll(".suggested")) {
      const here = JSON.parse(each.dataset.suggestions);
      const people = here.map((name) => suggesters[name.slice(0, name.lastIndexOf("-"))]).filter(Boolean);
      each.classList.remove(...[...each.classList].filter((name) => name.startsWith("peer-")));
      if (people.length) each.classList.add(`peer-${people[0].colour}`);
      each.classList.toggle("active", here.includes(active));
      const what = each.localName === "ins" ? "add this" : each.localName === "del" ? "delete this" : each.localName === "span" ? "change how this looks" : "change this paragraph";
      if (people.length) each.title = `${[...new Set(people.map(({ name }) => name))].join(" and ")} suggested to ${what}`; else each.removeAttribute("title");
    }
    const { shown } = this.editor;
    const origin = this.getBoundingClientRect();
    const box = (className, { left, top, width, height }) => {
      const element = document.createElement("div");
      element.className = className;
      Object.assign(element.style, { left: `${left - origin.left}px`, top: `${top - origin.top}px`, height: `${height}px` });
      if (width !== undefined) element.style.width = `${width}px`;
      return element;
    };
    this.replaceChildren(...peers.flatMap(({ name, colour, anchor, head }) => {
      const at = (position) => Math.min(position, shown.size);
      const from = at(Math.min(anchor, head));
      const to = at(Math.max(anchor, head));
      const boxes = from === to ? [] : [...rangeBetween(shown, from, to).getClientRects()].slice(0, 300);
      const place = caretBox(shown, at(head));
      const caret = box(`caret peer-${colour}`, { left: place.left, top: place.top, height: place.height });
      const label = document.createElement("span");
      label.textContent = name;
      caret.append(label);
      if (place.left - origin.left > origin.width - 120) caret.classList.add("flip");
      return [...boxes.map((each) => box(`selection peer-${colour}`, each)), caret];
    }));
  }

  reveal(thread) {
    const anchor = [...this.editor.root.querySelectorAll(".anchor, .suggested")].find((each) => JSON.parse(each.dataset.threads ?? each.dataset.suggestions).includes(thread));
    anchor?.scrollIntoView({ block: "center", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
  }
}
customElements.define("folio-overlay", FolioOverlay);

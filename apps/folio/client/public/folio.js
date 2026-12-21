// The two things Elm cannot do itself: hold a WebSocket and keep the caret in
// place while other people edit. All decisions about the text are made in Elm.

const toUtf16Splice = (before, after) => {
  const max = Math.min(before.length, after.length);
  let start = 0;
  while (start < max && before[start] === after[start]) start++;
  let end = 0;
  while (end < max - start && before[before.length - 1 - end] === after[after.length - 1 - end]) end++;
  return { start, removed: before.length - start - end, inserted: after.length - start - end };
};

const moved = (offset, { start, removed, inserted }) =>
  offset <= start ? offset : offset >= start + removed ? offset + inserted - removed : start + inserted;

// `content` is { revision, text }. Each `edit` event names the revision the
// user was looking at, because Elm may already hold newer text not yet drawn.
class FolioEditor extends HTMLElement {
  constructor() {
    super();
    this.area = document.createElement("textarea");
    this.area.setAttribute("aria-label", "Document text");
    this.area.disabled = true;
    this.revision = -1;
    this.waiting = null;
    this.composing = false;
    this.area.addEventListener("compositionstart", () => { this.composing = true; });
    this.area.addEventListener("compositionend", () => {
      this.composing = false;
      this.report();
      if (this.waiting) this.show(this.waiting);
    });
    this.area.addEventListener("input", () => { if (!this.composing) this.report(); });
  }

  connectedCallback() { if (!this.area.isConnected) this.append(this.area); }

  report() {
    this.dispatchEvent(new CustomEvent("edit", { detail: { revision: this.revision, text: this.area.value } }));
  }

  set enabled(value) { this.area.disabled = !value; }

  set content(next) { if (this.composing) this.waiting = next; else this.show(next); }

  show({ revision, text }) {
    this.waiting = null;
    if (revision === this.revision) return;
    this.revision = revision;
    if (text === this.area.value) return;
    const { selectionStart, selectionEnd, selectionDirection, scrollTop } = this.area;
    const splice = toUtf16Splice(this.area.value, text);
    this.area.value = text;
    this.area.setSelectionRange(moved(selectionStart, splice), moved(selectionEnd, splice), selectionDirection);
    this.area.scrollTop = scrollTop;
  }
}
customElements.define("folio-editor", FolioEditor);

const name = location.pathname.split("/").pop();
const app = Elm.Main.init({ node: document.getElementById("app"), flags: name });

let socket = null;
let delay = 500;
const connect = () => {
  const scheme = location.protocol === "https:" ? "wss:" : "ws:";
  socket = new WebSocket(`${scheme}//${location.host}${location.pathname}/socket`);
  socket.onopen = () => app.ports.connected.send(null);
  socket.onmessage = (event) => { delay = 500; app.ports.received.send(event.data); };
  socket.onclose = () => {
    app.ports.disconnected.send(null);
    setTimeout(connect, delay * (0.5 + Math.random()));
    delay = Math.min(delay * 2, 15000);
  };
};
app.ports.send.subscribe((text) => { if (socket.readyState === WebSocket.OPEN) socket.send(text); });
connect();

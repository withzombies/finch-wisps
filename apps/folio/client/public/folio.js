// Starts the Elm program and does what it cannot do itself: hold a WebSocket,
// open dialogs, move the focus and copy. The editor element is in ../editor.

const app = Elm.Main.init({ flags: { now: Date.now(), mac: /Mac|iPhone|iPad/.test(navigator.platform) } });

// One socket at a time, reopened after a growing pause until Elm closes it.
let link = null;
const connect = (mine) => {
  const scheme = location.protocol === "https:" ? "wss:" : "ws:";
  mine.socket = new WebSocket(`${scheme}//${location.host}${mine.path}`);
  let opened = false;
  mine.socket.onopen = () => { opened = true; if (mine === link) app.ports.socketEvents.send({}); };
  mine.socket.onmessage = ({ data }) => { mine.delay = 500; if (mine === link) app.ports.socketEvents.send({ message: data }); };
  mine.socket.onclose = () => {
    if (mine !== link) return;
    app.ports.socketEvents.send({ closed: opened });
    mine.timer = setTimeout(() => connect(mine), mine.delay * (0.5 + Math.random()));
    mine.delay = Math.min(mine.delay * 2, 15000);
  };
};
const drop = () => { if (link) { clearTimeout(link.timer); const { socket } = link; link = null; socket.close(); } };
app.ports.openSocket.subscribe((path) => { drop(); link = { path, delay: 500 }; connect(link); });
app.ports.closeSocket.subscribe((path) => { if (link?.path === path) drop(); });
app.ports.send.subscribe((text) => { if (link?.socket.readyState === WebSocket.OPEN) link.socket.send(text); });

let guarded = false;
addEventListener("beforeunload", (event) => { if (guarded) event.preventDefault(); });

const commands = {
  focus: () => document.querySelector("folio-editor")?.focusText(),
  image: () => document.querySelector("folio-editor")?.chooseImages(),
  print: () => print(),
  dialog: (id) => { const dialog = document.getElementById(id); if (dialog && !dialog.open) dialog.showModal(); },
  reveal: (thread) => document.querySelector("folio-overlay")?.reveal(thread),
  copy: (text) => navigator.clipboard?.writeText(text),
  guard: (unsaved) => { guarded = unsaved; },
};
// A frame later, so that Elm has drawn what the command is about.
app.ports.command.subscribe(({ name, value }) => {
  if (name === "guard" || name === "copy") commands[name](value);
  else requestAnimationFrame(() => requestAnimationFrame(() => commands[name](value)));
});

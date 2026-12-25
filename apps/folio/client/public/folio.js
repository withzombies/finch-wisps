// Starts the Elm program and does what it cannot do itself: hold a WebSocket,
// open dialogs, move the focus and copy. The editor element is in ../editor, and
// what is kept in the browser is in ../device.

const app = Elm.Main.init({ flags: { now: Date.now(), mac: /Mac|iPhone|iPad/.test(navigator.platform) } });

const device = new FolioDevice((event) => app.ports.deviceEvents.send(event));

addEventListener("folio-picture", ({ detail }) => device.keepPicture(detail));

// One socket at a time, reopened after a growing pause until Elm closes it.
let link = null;
const connect = async (mine) => {
  const again = (opened) => {
    if (mine !== link) return;
    app.ports.socketEvents.send({ closed: opened });
    if (!opened) device.recall();
    mine.timer = setTimeout(() => connect(mine), mine.delay * (0.5 + Math.random()));
    mine.delay = Math.min(mine.delay * 2, 15000);
  };
  if (!await device.prepare()) return again(false);
  if (mine !== link) return;
  // Read or fetched while the socket opens, and before Elm says what it has.
  const beginning = device.begin();
  const scheme = location.protocol === "https:" ? "wss:" : "ws:";
  mine.socket = new WebSocket(`${scheme}//${location.host}${mine.path}`);
  let opened = false;
  const before = mine.delay;
  mine.socket.onopen = async () => { opened = true; await beginning; if (mine === link) app.ports.socketEvents.send({}); };
  mine.socket.onmessage = ({ data }) => { mine.delay = 500; if (mine === link) { device.heard(data); app.ports.socketEvents.send({ message: data }); } };
  mine.socket.onclose = ({ code, reason }) => {
    // The server has trouble, so come back later each time.
    if (code === 1011 || code === 1013) mine.delay = before;
    // With these it says that coming back would not help. Elm decides, and may drop the link.
    // Only over HTTP does it say what to do about a sign-in that ended.
    const ended = code === 1009 || (code >= 4400 && code < 4500 && code !== 4401);
    if (ended && mine === link) app.ports.socketEvents.send({ code, reason });
    again(opened && code !== 4401);
  };
};
const drop = () => { if (link) { clearTimeout(link.timer); const { socket } = link; link = null; device.leave(); socket?.close(); } };
app.ports.openSocket.subscribe((path) => { drop(); link = { path, delay: 500 }; device.enter(path.split("/")[2]); connect(link); });
app.ports.closeSocket.subscribe((path) => { if (link?.path === path) drop(); });
app.ports.send.subscribe((text) => { if (link?.socket?.readyState === WebSocket.OPEN) link.socket.send(text); });

app.ports.toDevice.subscribe(({ name, value }) => ({
  keep: () => device.keep(value, link?.socket?.readyState === WebSocket.OPEN),
  dropSite: () => device.dropSite(value),
  dropCopy: () => device.dropCopy(value),
  dropDocument: () => device.dropDocument(value),
  dropLeftovers: () => device.dropLeftovers(value),
  signedIn: () => device.signedIn(value),
  unsent: () => device.unsent(),
  library: () => device.library(),
  signedOut: () => device.signedOut(),
  replaced: () => device.replaced(),
}[name]()));

// Only pages served over HTTPS or from this computer may have one.
navigator.serviceWorker?.register("/worker.js").catch(() => {});

let guarded = false;
addEventListener("beforeunload", (event) => { if (guarded) event.preventDefault(); });

const commands = {
  focus: () => document.querySelector("folio-editor")?.focusText(),
  image: () => document.querySelector("folio-editor")?.chooseImages(),
  import: () => document.querySelector("folio-editor")?.chooseDocument(),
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

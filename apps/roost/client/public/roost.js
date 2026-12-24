// Starts the Elm program and connects it to the call.
"use strict";

const call = new Call((event) => app.ports.fromCall.send(event));

// Whether this video can stay in a small window while other apps or tabs are used. Safari
// says no to any video that has no picture yet. In an app on the Home Screen of an iPhone
// only the first of these questions gets a true answer.
const canFloat = (video) => video.webkitSupportsPresentationMode?.("picture-in-picture") ?? !!document.pictureInPictureEnabled;

// <roost-video place="3">: what that place shows. <roost-video place="me">: one's own
// camera. They have no `autoplay`, since Safari may pause such videos when it believes that
// nobody sees them. Elm puts them where it wants, and the stream follows. With `measured`, the size
// of the picture and its bits a second stand on it.
customElements.define("roost-video", class extends HTMLElement {
  static observedAttributes = ["place", "measured"];
  connectedCallback() {
    this.video ??= Object.assign(document.createElement("video"), { playsInline: true, muted: true, onpause: () => this.resume(), onenterpictureinpicture: ({ target }) => target.play().catch(() => {}), onleavepictureinpicture: ({ target }) => { target.play().catch(() => {}); call.wake(); }, onloadedmetadata: ({ target }) => app.ports.fromCall.send({ canFloat: canFloat(target) }) });
    if (!this.video.isConnected) this.append(this.video);
    this.show();
  }
  disconnectedCallback() { clearInterval(this.timer); }
  attributeChangedCallback() { if (this.video) this.show(); }
  show() {
    const place = this.getAttribute("place"), stream = place === "me" ? call.own : call.places[Number(place)];
    if (this.video.srcObject !== stream) this.video.srcObject = stream;
    this.video.play().catch(() => {});
    clearInterval(this.timer); this.figures?.remove(); this.had = {};
    if (!this.hasAttribute("measured")) return;
    this.append(this.figures = Object.assign(document.createElement("span"), { className: "figures" }));
    this.timer = setInterval(() => this.measure(), 1000); this.measure();
  }
  // Safari pauses a video as it goes into the small window, and leaves it so afterwards.
  // Nobody can pause a call, so go on. If that is undone at once, wait longer each time.
  // One's own camera is paused while another app is used, and comes back by itself.
  resume() {
    if (this.getAttribute("place") === "me") return;
    const now = performance.now(); this.pause = now - (this.paused ?? -1e4) > 5000 ? 100 : Math.min(this.pause * 2, 3000); this.paused = now;
    clearTimeout(this.resuming); this.resuming = setTimeout(() => this.isConnected && this.video.play().catch(() => {}), this.pause);
  }
  async measure() {
    const place = this.getAttribute("place"), figures = this.figures, had = this.had, lines = [], isSmall = !!this.closest(".small");
    for (const one of await call.counts(place).catch(() => [])) {
      const old = had[one.id], bytes = one.bytesReceived ?? one.bytesSent; had[one.id] = { ...one, bytes };
      const rate = old && one.timestamp > old.timestamp ? (bytes - old.bytes) * 8 / (one.timestamp - old.timestamp) : 0;
      // A size that nobody watches still sends a few bytes in some browsers.
      if (rate < 5) continue;
      const lost = Math.max(0, (one.packetsLost ?? 0) - (old.packetsLost ?? 0)), came = (one.packetsReceived ?? 0) - (old.packetsReceived ?? 0);
      // A phone held upright has its lines the other way round.
      const size = Math.min(one.frameWidth ?? 0, one.frameHeight ?? 0);
      lines.push([size, [size ? `${size}p` : "", rate < 1000 ? `${Math.round(rate)} kbit/s` : `${(rate / 1000).toFixed(1)} Mbit/s`, isSmall ? "" : `${Math.round(one.framesPerSecond ?? 0)} fps`, lost && !isSmall ? `${(100 * lost / (lost + came)).toFixed(1)}% lost` : ""].filter(Boolean).join(" · ")]);
    }
    // Something else may be shown here by now.
    if (figures === this.figures) figures.textContent = lines.sort(([a], [b]) => b - a).map(([, text]) => text).join("\n");
  }
});

const app = Elm.Main.init({ flags: { origin: location.origin } });

// Two soft notes: somebody is at the door, and the host may be looking elsewhere.
function chime() {
  const sound = chime.sound ??= new AudioContext(), begin = sound.currentTime;
  for (const [n, tone] of [660, 880].entries()) {
    const note = new OscillatorNode(sound, { frequency: tone }), gain = new GainNode(sound, { gain: 0 }), at = begin + n * 0.18;
    gain.gain.linearRampToValueAtTime(0.12, at + 0.02); gain.gain.setValueAtTime(0.12, at + 0.02); gain.gain.exponentialRampToValueAtTime(0.001, at + 0.5);
    note.connect(gain).connect(sound.destination); note.start(at); note.stop(at + 0.5);
  }
}

const commands = {
  preview: (wanted) => call.preview(wanted),
  take: () => call.take(),
  join: (value) => call.join(value),
  share: (isOn) => call.share(isOn),
  send: (value) => call.send(value),
  microphone: (isOn) => call.set("audio", isOn),
  camera: (isOn) => call.set("video", isOn),
  leave: () => call.release(),
  allowSound: () => call.allowSound(),
  // Pages without https have no clipboard, and a browser may refuse.
  copy: async (text) => { const isDone = await (navigator.clipboard?.writeText(text) ?? Promise.reject()).then(() => true, () => false); app.ports.fromCall.send({ copied: isDone }); },
  // Elm draws first.
  focus: (id) => requestAnimationFrame(() => document.getElementById(id)?.focus()),
  chime,
  // The large place in a window of its own, or back.
  float: async () => {
    if (document.pictureInPictureElement) return document.exitPictureInPicture();
    const video = document.querySelector(".large video"); if (!video) return;
    // On iPhones and iPads (Safari 27.3) the small window is black as long as the page
    // holds the camera, even one that is turned off. The microphone does no harm.
    if (navigator.maxTouchPoints > 1 && video.webkitSupportsPresentationMode) call.rest();
    await video.requestPictureInPicture().catch((error) => { console.warn("no small window", error); return call.wake(); });
  },
  bottom: (id) => requestAnimationFrame(() => { const list = document.getElementById(id); if (list) list.scrollTop = list.scrollHeight; }),
};
document.addEventListener("visibilitychange", () => { if (!document.hidden && !document.pictureInPictureElement) call.wake(); });
app.ports.toCall.subscribe(({ name, value }) => commands[name](value));

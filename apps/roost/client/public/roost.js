// Starts the Elm program and connects it to the call.
"use strict";

const call = new Call((event) => app.ports.fromCall.send(event));

// <roost-video place="3">: what that place shows. <roost-video place="me">: one's own
// camera. Elm puts them where it wants, and the stream follows.
customElements.define("roost-video", class extends HTMLElement {
  static observedAttributes = ["place"];
  connectedCallback() {
    this.video ??= Object.assign(document.createElement("video"), { autoplay: true, playsInline: true, muted: true });
    if (!this.video.isConnected) this.append(this.video);
    this.show();
  }
  attributeChangedCallback() { if (this.video) this.show(); }
  show() {
    const place = this.getAttribute("place"), stream = place === "me" ? call.own : call.places[Number(place)];
    if (this.video.srcObject !== stream) this.video.srcObject = stream;
    this.video.play().catch(() => {});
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
  bottom: (id) => requestAnimationFrame(() => { const list = document.getElementById(id); if (list) list.scrollTop = list.scrollHeight; }),
};
app.ports.toCall.subscribe(({ name, value }) => commands[name](value));

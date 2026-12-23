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

const commands = {
  preview: () => call.preview(),
  join: (value) => call.join(value),
  share: (isOn) => call.share(isOn),
  send: (value) => call.send(value),
  microphone: (isOn) => call.set("audio", isOn),
  camera: (isOn) => call.set("video", isOn),
  leave: () => call.release(),
  allowSound: () => call.allowSound(),
  copy: (text) => navigator.clipboard?.writeText(text),
  bottom: (id) => requestAnimationFrame(() => { const list = document.getElementById(id); if (list) list.scrollTop = list.scrollHeight; }),
};
app.ports.toCall.subscribe(({ name, value }) => commands[name](value));

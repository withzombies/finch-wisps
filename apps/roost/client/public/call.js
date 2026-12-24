// The camera, the microphone and the connection. Elm decides when, and this does it.
// One `Call` lives as long as the page. `say` tells Elm what happened.
"use strict";

const PLACES = 9, VOICES = 3;
// The three sizes of the camera: lines and bits a second. The server says which set. The
// numbers are also in src/live/room.finch.
const USUAL = [[180, 150000], [360, 500000], [720, 2500000]], SMALL_CALL = [[360, 500000], [720, 2500000], [1080, 4500000]];

// How to send this track in those sizes. A camera that has no more than 720 lines leaves
// the largest out. A screen is always sent whole, and at a half and a quarter. Sizes that
// nobody watches are left out as well, once the server has said so.
const sizes = (track, isHigh, isScreen, watched = ["q", "h", "f"]) => {
  const { width, height } = track?.getSettings() ?? {}, has = Math.min(width || 1280, height || 720), hasLarge = isScreen || !isHigh || has > 720;
  // Whoever watches the largest gets the next one if there is none.
  const isWatched = (rid) => watched.includes(rid) || (rid === "h" && !hasLarge && watched.includes("f"));
  return (isHigh ? SMALL_CALL : USUAL).map(([lines, maxBitrate], n) => ({
    rid: "qhf"[n], maxBitrate, scaleResolutionDownBy: isScreen ? 4 / 2 ** n : Math.max(1, has / lines),
    active: isWatched("qhf"[n]) && (n < 2 || hasLarge),
  }));
};

class Call {
  constructor(say) {
    this.say = say;
    this.own = new MediaStream();
    this.screen = null;
    this.places = Array.from({ length: PLACES }, () => new MediaStream());
    this.link = null;
    // Counts how often the page has let go of the devices. What the browser grants only
    // after that must not stay on.
    this.age = 0;
    this.wanted = {}; this.choices = [];
    // The server knows by this that a page which comes back is the same one.
    this.page = [...crypto.getRandomValues(new Uint8Array(16))].map((n) => n.toString(16).padStart(2, "0")).join("");
  }

  // Ask for the devices. Without a camera or microphone one can still watch.
  // `wanted` names a camera or microphone that somebody has picked.
  async preview(wanted) {
    this.release(); const age = this.age;
    Object.assign(this.wanted, wanted);
    const { audio, video } = this.wishes();
    const ask = (wish) => navigator.mediaDevices.getUserMedia(wish).then((s) => s.getTracks(), (error) => error);
    let got = navigator.mediaDevices ? await ask({ audio, video }) : new Error("insecure"), why = null;
    // The one that was picked is no longer there, so take any.
    if (got.name === "OverconstrainedError" && age === this.age && (this.wanted.audio || this.wanted.video)) { this.wanted = {}; return this.preview(); }
    if (!Array.isArray(got)) {
      why = got.name === "NotAllowedError" ? "blocked" : got.message === "insecure" ? "insecure" : "missing";
      // One may be allowed though the other is not. But whoever has just said no must not
      // be asked twice more.
      const [hears, sees] = await Promise.all(["microphone", "camera"].map((name) => navigator.permissions.query({ name }).then((p) => p.state, () => "prompt")));
      const may = (state, other) => why === "missing" || (why === "blocked" && (state === "granted" || (state === "prompt" && other === "denied")));
      const each = await Promise.all([may(hears, sees) && ask({ audio }), may(sees, hears) && ask({ video })]);
      got = each.filter(Array.isArray).flat();
    }
    if (age !== this.age) { for (const track of got) track.stop(); return; }
    for (const track of got) this.keep(track);
    this.told(why);
    // What there is to choose from comes later, and in some browsers never.
    const all = await navigator.mediaDevices?.enumerateDevices().catch(() => []) ?? [];
    if (age !== this.age) return;
    this.choices = all.filter((one) => one.deviceId && one.label && (one.kind === "audioinput" || one.kind === "videoinput")).map((one) => ({ kind: one.kind === "audioinput" ? "audio" : "video", id: one.deviceId, name: one.label }));
    this.told(this.why);
  }

  wishes() {
    const pick = (kind) => this.wanted[kind] ? { deviceId: { exact: this.wanted[kind] } } : {};
    return { audio: { ...pick("audio"), echoCancellation: true, noiseSuppression: true, autoGainControl: true }, video: { ...pick("video"), width: { ideal: 1920 }, height: { ideal: 1080 }, frameRate: { ideal: 30, max: 30 } } };
  }

  keep(track) {
    this.own.addTrack(track);
    // Somebody pulled the plug, or took the permission back.
    track.addEventListener("ended", () => this.gone(track));
    // Other browsers also do this for a moment without any reason.
    track.addEventListener("mute", () => setTimeout(() => this.held(), 1000));
    track.addEventListener("unmute", () => this.held());
  }

  // Safari gives the camera and microphone only to the page that asked last. The one
  // before sends black and silence from then on, also after the other has ended.
  held() {
    const isHeld = this.own.getTracks().some((track) => track.muted);
    if (isHeld && !this.why) this.told("taken");
    if (!isHeld && this.why === "taken") this.told(null);
  }

  // Take them back in the middle of a call.
  async take() {
    if (this.resting) return this.wake();
    const age = this.age, old = this.own.getTracks(), wishes = this.wishes(), isOn = (kind) => old.find((track) => track.kind === kind)?.enabled;
    const wish = Object.fromEntries(old.map(({ kind }) => [kind, wishes[kind]]));
    const got = await navigator.mediaDevices.getUserMedia(wish).then((s) => s.getTracks(), () => []);
    if (age !== this.age) { for (const track of got) track.stop(); return; }
    if (!got.length) return;
    for (const track of old) { this.own.removeTrack(track); track.stop(); }
    const peer = this.link?.peer;
    for (const track of got) {
      // What was off, or was turned off by a host meanwhile, stays off.
      track.enabled = isOn(track.kind); this.keep(track);
      if (track.kind === "audio") peer?.microphone.sender.replaceTrack(track).catch(() => {});
      else if (!this.screen) peer?.camera.sender.replaceTrack(track).then(() => this.resize(), () => {});
    }
    this.told(null);
  }

  // Let go of the camera for a while, though not of the microphone.
  rest() {
    const [track] = this.own.getVideoTracks(); if (!track) return;
    this.resting = {}; track.stop(); this.own.removeTrack(track);
    if (!this.screen) this.link?.peer?.camera.sender.replaceTrack(null).catch(() => {});
    this.told("resting");
  }

  // And take it back. An app that is not in front does not get one, so ask again later.
  async wake() {
    const resting = this.resting, age = this.age; if (!resting || resting.isWaking) return;
    resting.isWaking = true;
    const got = await navigator.mediaDevices.getUserMedia({ video: this.wishes().video }).then((s) => s.getTracks(), () => []);
    resting.isWaking = false;
    if (age !== this.age || resting !== this.resting) { for (const track of got) track.stop(); return; }
    if (!got.length) return this.told("asleep");
    this.resting = null;
    // Elm turns it on, unless it was off before.
    for (const track of got) { track.enabled = false; this.keep(track); }
    if (!this.screen) this.link?.peer?.camera.sender.replaceTrack(got[0]).then(() => this.resize(), () => {});
    this.told(null); this.held();
  }

  gone(track) { this.own.removeTrack(track); this.told(track.kind + " ended"); }

  told(why) {
    this.why = why;
    const [sound] = this.own.getAudioTracks(), [picture] = this.own.getVideoTracks(), used = (track) => track?.getSettings().deviceId;
    const choices = this.choices.map((one) => ({ ...one, isUsed: one.id === used(one.kind === "audio" ? sound : picture) }));
    this.say({ devices: { microphone: !!sound, camera: !!picture, why, choices, canShare: !!navigator.mediaDevices?.getDisplayMedia } });
  }

  // A track that is off sends silence or black, and the camera's light goes out where
  // the browser does that.
  set(kind, isOn) { for (const track of this.own.getTracks()) if (track.kind === kind) track.enabled = isOn; }

  // Send the screen in place of the camera. The others see it large.
  async share(isOn) {
    if (!isOn) return this.showScreen(null);
    const link = this.link;
    // Four times 1080 lines take far more than the server lets through while they scroll,
    // and would come in jerks.
    // Nobody has to say why they pressed "Cancel".
    const stream = await navigator.mediaDevices.getDisplayMedia({ video: { width: { max: 2560 }, height: { max: 1440 }, frameRate: { max: 15 } } }).catch(() => null);
    const [track] = stream?.getVideoTracks() ?? [];
    if (!track) return;
    if (!this.link || this.link !== link) return track.stop();
    // Sharp letters matter more than smooth movement.
    track.contentHint = "detail";
    // The browser has a button of its own to end it.
    track.addEventListener("ended", () => { if (this.screen === track) this.showScreen(null); });
    this.showScreen(track);
  }

  showScreen(track) {
    if (this.screen === track) return;
    this.screen?.stop(); this.screen = track;
    const next = track ?? this.own.getVideoTracks()[0] ?? null;
    this.link?.peer?.camera.sender.replaceTrack(next).then(() => this.resize(), () => {});
    this.say({ sharing: !!track });
  }

  // One change after another, since a browser refuses one that begins before the last
  // is done.
  resize() {
    const link = this.link, sender = link?.peer?.camera.sender; if (!sender) return;
    link.resizing = (link.resizing ?? Promise.resolve()).then(() => {
      const all = sender.getParameters(); if (!all.encodings?.length) return;
      const next = sizes(sender.track, link.isHigh, !!this.screen, link.watched);
      for (const one of all.encodings) Object.assign(one, next.find((each) => each.rid === one.rid));
      return sender.setParameters(all);
    }).catch(() => {});
  }

  // Hold a connection to the room until `leave`, and open it again whenever it breaks.
  join({ code, microphone, camera }) {
    this.leave();
    this.link = { code, microphone, camera, delay: 500, patience: 8000 };
    this.open(this.link);
  }

  open(link) {
    let isOpen = false;
    const before = link.delay;
    const socket = link.socket = new WebSocket(`${location.protocol === "https:" ? "wss:" : "ws:"}//${location.host}/m/${link.code}/socket`);
    socket.onopen = () => { isOpen = true; if (link !== this.link) return; this.send({ case: "hello", data: { page: this.page, microphone: link.microphone, camera: link.camera } }); };
    socket.onmessage = ({ data }) => { if (link === this.link) this.heard(link, JSON.parse(data)); };
    socket.onclose = async ({ code, reason }) => {
      if (link !== this.link) return;
      // Only with these does the server say that coming back would not help.
      if (code === 1009 || (code >= 4400 && code < 4500)) return this.refused(reason);
      // The server has trouble, so come back later each time.
      if (code === 1011 || code === 1013) link.delay = before;
      // Browsers do not say why a socket does not open, so ask in another way.
      const status = isOpen ? 0 : await fetch(`/api/rooms/${link.code}`).then((r) => r.status, () => 0);
      if (link !== this.link) return;
      if (status !== 401 && status !== 404) return this.again(link);
      this.refused(status === 401 ? "you have signed out" : "the host has closed this room");
    };
  }

  refused(reason) { this.leave(); this.say({ message: { case: "refused", data: { reason } } }); }

  heard(link, message) {
    if (message.case === "detail") { link.isHigh = message.data.isHigh; return this.resize(); }
    if (message.case === "watched") { link.watched = message.data.sizes; return this.resize(); }
    if (message.case === "welcome") { link.delay = 500; link.isHigh = false; this.connect(link); }
    if (message.case === "answer") return link.peer?.setRemoteDescription({ type: "answer", sdp: message.data.sdp }).catch(() => this.again(link));
    this.say({ message });
  }

  again(link) {
    link.socket.onclose = null; link.socket.close(); this.hangUp(link);
    this.say({ lost: true });
    link.timer = setTimeout(() => link === this.link && this.open(link), link.delay * (0.5 + Math.random()));
    link.delay = Math.min(link.delay * 2, 10000);
  }

  async connect(link) {
    this.hangUp(link); link.watched = undefined;
    const peer = link.peer = new RTCPeerConnection(), [sound] = this.own.getAudioTracks(), picture = this.screen ?? this.own.getVideoTracks()[0];
    peer.microphone = peer.addTransceiver(sound ?? "audio", { direction: "sendonly", streams: [this.own] });
    peer.camera = peer.addTransceiver(picture ?? "video", { direction: "sendonly", streams: [this.own], sendEncodings: sizes(picture, link.isHigh, !!this.screen) });
    const places = this.places.map(() => peer.addTransceiver("video", { direction: "recvonly" }));
    peer.places = places;
    for (let n = 0; n < VOICES; n++) peer.addTransceiver("audio", { direction: "recvonly" });
    peer.ontrack = ({ track, transceiver }) => {
      const place = places.indexOf(transceiver);
      if (place < 0) return this.hear(link, track);
      for (const old of this.places[place].getTracks()) this.places[place].removeTrack(old);
      this.places[place].addTrack(track);
    };
    // A short break heals by itself. "failed" does not.
    peer.onconnectionstatechange = () => {
      if (link.peer !== peer) return;
      if (peer.connectionState === "connected") { clearTimeout(link.waiting); link.patience = 8000; this.say({ connected: true }); this.watch(link, peer); }
      if (peer.connectionState === "failed") this.again(link);
    };
    // One that never begins does not fail either, for example if its answer got lost. A slow
    // network gets more time with each attempt.
    link.waiting = setTimeout(() => { if (link.peer === peer) { this.say({ lost: true }); this.connect(link); } }, link.patience);
    link.patience = Math.min(link.patience * 2, 30000);
    try {
      await peer.setLocalDescription(await peer.createOffer());
      await new Promise((done) => { const look = () => peer.iceGatheringState === "complete" && done(); peer.onicegatheringstatechange = look; look(); setTimeout(done, 2000); });
    } catch { return link.peer === peer && this.again(link); }
    if (link.peer === peer) this.send({ case: "offer", data: { sdp: peer.localDescription.sdp } });
  }

  // When a page moves to another network, its own packets still arrive, but the server may
  // go on answering to the old address for long, and the browser finds nothing wrong. As
  // long as we send something, the server reports on it every second. So if nothing comes
  // for four, begin the connection anew.
  watch(link, peer) {
    let had = -1, quiet = 0;
    const timer = setInterval(async () => {
      if (link.peer !== peer || peer.connectionState === "closed") return clearInterval(timer);
      let now = 0;
      for (const one of (await peer.getStats()).values()) if (one.type === "candidate-pair") now += one.bytesReceived ?? 0;
      const isSending = this.own.getTracks().length > 0 || this.screen;
      quiet = now === had && isSending && peer.connectionState === "connected" ? quiet + 1 : 0; had = now;
      if (quiet < 4 || link.peer !== peer) return;
      clearInterval(timer); this.say({ lost: true }); this.connect(link);
    }, 1000);
  }

  // What the browser counts for the picture on this place, or for each size of one's own.
  async counts(place) {
    const peer = this.link?.peer, end = place === "me" ? peer?.camera?.sender : peer?.places?.[place]?.receiver;
    return [...(await end?.getStats())?.values() ?? []].filter((one) => one.type === "inbound-rtp" || one.type === "outbound-rtp");
  }

  hear(link, track) {
    const sound = new Audio(); sound.srcObject = new MediaStream([track]);
    (link.sounds ??= []).push(sound);
    this.play(sound);
  }

  // Anything but a refusal has other causes, such as a connection that has just ended.
  play(sound) { sound.play().catch((e) => { if (e.name === "NotAllowedError") this.say({ silent: true }); }); }

  // After a press of a button browsers allow sound.
  allowSound() { for (const sound of this.link?.sounds ?? []) this.play(sound); }

  hangUp(link) {
    clearTimeout(link.waiting);
    link.peer?.close(); link.peer = null;
    for (const sound of link.sounds ?? []) sound.srcObject = null;
    link.sounds = [];
  }

  send(message) {
    const link = this.link; if (!link) return;
    // What a page that comes back has to say in its hello.
    if (message.case === "devices") Object.assign(link, message.data);
    if (link.socket.readyState === WebSocket.OPEN) link.socket.send(JSON.stringify(message));
  }

  leave() {
    const link = this.link; if (!link) return;
    this.link = null; clearTimeout(link.timer);
    this.screen?.stop(); this.screen = null;
    link.socket.close(); this.hangUp(link);
  }

  // Also the camera and its light.
  release() { this.age++; this.resting = null; this.leave(); for (const track of this.own.getTracks()) { track.stop(); this.own.removeTrack(track); } }
}

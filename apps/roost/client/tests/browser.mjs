// Real Chrome tabs with pretend cameras in a real room. From the root of the workspace,
// after build.sh and `finch build -p roost`. Add part of a scenario's name to run it alone.
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { createSocket } from "node:dgram";
import { networkInterfaces, tmpdir } from "node:os";
import { join } from "node:path";
import { launch, launchFirefox, sleep } from "./chrome.mjs";

const at = "127.0.0.1:8190", site = `http://${at}/`, only = process.argv[2] ?? "", pictures = process.env.PICTURES;
if (pictures) mkdirSync(pictures, { recursive: true });
// `BROWSER=firefox` for the same in Firefox. To a page that may not use the camera, it
// does not let on that there is a 127.0.0.1, so there the server needs a real address.
const isFirefox = process.env.BROWSER === "firefox";
const outside = isFirefox && Object.values(networkInterfaces()).flat().find((one) => one.family === "IPv4" && !one.internal)?.address;
let log = "";
const serve = async (at, media, database, ...more) => {
  const server = spawn("target/debug/roost", ["--listen", at, "--media", `${outside || "127.0.0.1"}:${media}`, "--database", database, ...more], { stdio: ["ignore", "ignore", "pipe"] });
  // Also if a scenario fails before it could stop its own.
  process.on("exit", () => server.kill("SIGKILL"));
  server.stderr.on("data", (d) => { log += d; });
  for (let n = 0; ; n++) { if (await fetch(`http://${at}/`).then((r) => r.ok, () => false)) return server; if (n > 100) throw new Error("the server did not start: " + log); await sleep(100); }
};
const stop = async (server) => {
  const ended = new Promise((done) => server.on("exit", done)); server.kill("SIGTERM");
  if (await Promise.race([ended, sleep(5000).then(() => "late")]) !== 0) { server.kill("SIGKILL"); throw new Error(`the server did not end well: ${server.exitCode} ${log.slice(-500)}`); }
};
const server = await serve(at, 7190, ":memory:");
const start = (isAllowed) => isFirefox ? launchFirefox(isAllowed) : launch(site, [], ["--use-fake-device-for-media-stream", ...isAllowed ? ["--use-fake-ui-for-media-stream", "--auto-select-desktop-capture-source=Roost"] : ["--deny-permission-prompts"]]);
const browser = await start(true), blocked = only && !"who refuses the camera can still watch".includes(only) ? null : await start(false);

const until = async (what, look, ms = 10000) => {
  const end = Date.now() + ms; let last;
  while (Date.now() < end) { try { last = await look(); if (last) return last; } catch (e) { last = e.message; } await sleep(50); }
  throw new Error(`never happened: ${what} (${JSON.stringify(last)})`);
};
const same = (what, a, b) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: ${JSON.stringify(a)} instead of ${JSON.stringify(b)}`); };

class Unsupported extends Error {}
let accounts = 0;

class Page {
  // Somebody with an account of their own, already signed in unless `isSignedIn` is false.
  static async open(url, name, { from = browser, isSignedIn = true, home = site } = {}) {
    const page = new Page(); page.name = name; page.account = `p${++accounts}`; page.run = await from.open(home);
    if (isSignedIn) same(`${name} has an account`, await page.run(`fetch("/api/accounts", { method: "POST", headers: { "Content-Type": "application/json" }, body: ${JSON.stringify(JSON.stringify({ name: page.account, shown: name, password: "correct horse battery" }))} }).then((r) => r.status)`), 201);
    await page.go(url);
    return page;
  }
  // The old page is ready too, for as long as it is there.
  async go(url) { await this.run(`window.isOld = true; void setTimeout(() => { location.href = ${JSON.stringify(url)}; if (location.href === ${JSON.stringify(url)}) location.reload(); }, 0)`); await until("the page", () => this.run(`!window.isOld && document.readyState === "complete" && document.body.childElementCount > 0`)); }
  async openRoom(title, isOpen = true) { await this.type("#title", title); if (isOpen) await this.run(`document.querySelector("#is-open").click()`); await this.submit("#title"); return until("the room's address", async () => { const at = await this.run("location.href"); return at.includes("/m/") && at; }); }
  press(name) { return until(`a button ${name}`, () => this.run(`(() => { const b = [...document.querySelectorAll("button, a")].find((b) => !b.disabled && (b.getAttribute("aria-label") ?? b.textContent.trim()) === ${JSON.stringify(name)}); b?.click(); return !!b; })()`)); }
  type(where, text) { return until(`a field ${where}`, () => this.run(`(() => { const i = document.querySelector(${JSON.stringify(where)}); if (!i) return false; i.value = ${JSON.stringify(text)}; i.dispatchEvent(new Event("input", { bubbles: true })); return true; })()`)); }
  submit(where) { return this.run(`document.querySelector(${JSON.stringify(where)}).closest("form").requestSubmit()`); }
  text(where = "body") { return this.run(`document.querySelector(${JSON.stringify(where)})?.innerText ?? ""`); }
  // Every tile: [name, whether a moving picture is in it, large].
  tiles() { return this.run(`(async () => { const all = [...document.querySelectorAll(".tile")]; const moves = await Promise.all(all.map((t) => { const video = t.querySelector("video"); if (!video) return false; return new Promise((done) => { video.requestVideoFrameCallback(() => done(true)); setTimeout(done, 300, false); }); })); return all.map((t, i) => [t.querySelector(".name").innerText.replace(/^muted:\\s*/, "").replace(/, speaking/, "").replace(/, shows a screen/, "").trim(), moves[i], !!t.closest(".large")]); })()`); }
  // From the menu of a tile. The one of another tile may still be open for a moment.
  async choose(who, what) { await this.press(`More about ${who}`); await until(`the menu of ${who}`, () => this.run(`document.querySelector('.menu.open button')?.getAttribute("aria-label") === ${JSON.stringify(`More about ${who}`)}`)); await this.press(what); }
  async enter() { await this.press("Join now"); }
  async see(...names) { try { return await this.watch(names); } catch (error) { error.pages = [this]; throw error; } }
  async watch(names) { return await until(`${this.name} sees ${names}`, async () => { const seen = (await this.tiles()).filter(([, moves]) => moves).map(([n]) => n); return names.every((n) => seen.includes(n)); }); }
  // How many packets of others' sound come in this time. Somebody muted sends none, not
  // even of silence.
  async sound(ms = 600) { const count = () => this.run(`call.link.peer.getStats().then((all) => { let sum = 0; for (const one of all.values()) if (one.type === "inbound-rtp" && one.kind === "audio") sum += one.packetsReceived; return sum; })`); const before = await count(); await sleep(ms); return await count() - before; }
  large() { return this.tiles().then((all) => all.find(([, , large]) => large)?.[0]); }
}

// The first opens the room, and the others come in without being asked.
const meet = async (first, ...names) => {
  const host = await Page.open(site, first), link = await host.openRoom("Weekly");
  const all = [host, ...await Promise.all(names.map((name) => Page.open(link, name)))];
  for (const page of all) await page.enter();
  for (const page of all) await page.see(...[first, ...names].filter((n) => n !== page.name));
  return all;
};

const scenarios = {
  "somebody makes an account, opens a room and lets a friend in": async () => {
    const ada = await Page.open(site, "Ada", { isSignedIn: false });
    await ada.press("I am new here");
    await ada.type("#name", "A"); await ada.type("#password", "short"); await ada.submit("#name");
    await until("every mistake", async () => { const text = await ada.text(); return text.includes("must be 2 to 32") && text.includes("is required") && text.includes("at least 15"); });
    if (pictures) await ada.run.picture(`${pictures}/account.png`);
    await ada.type("#name", "ada"); await ada.type("#shown", "Ada"); await ada.type("#password", "correct horse battery"); await ada.submit("#name");
    await until("home", async () => (await ada.text()).includes("Hello, Ada"));
    await ada.type("#code", "nonsense"); await ada.submit("#code");
    await until("a word about the code", async () => (await ada.text()).includes("not a link or code"));
    const link = await ada.openRoom("Standup", false);
    await until("the lobby", async () => (await ada.text("h1")) === "Standup");
    if (pictures) { await sleep(300); await ada.run.picture(`${pictures}/lobby.png`); }
    same("the buttons are in the middle of the picture", await ada.run(`(() => { const m = document.querySelector(".mirror").getBoundingClientRect(), all = [...document.querySelectorAll(".mirror button")].map((b) => b.getBoundingClientRect()); return Math.abs((all[0].left + all.at(-1).right) / 2 - (m.left + m.right) / 2) < 2; })()`), true);
    await ada.enter(); await until("alone", async () => (await ada.text()).includes("Nobody else is here"));
    const bob = await Page.open(link, "Bob"); await bob.enter();
    await until("Bob waits", async () => (await bob.text()).includes("asked to let you in"));
    // The first try fails, which must not look as if a host had removed him.
    await bob.run("call.link.delay = 10, call.link.socket.close()"); await until("he waits again", async () => (await bob.run("call.link.socket.readyState")) === 1); await sleep(200); same("nothing untrue", (await bob.text()).includes("removed"), false);
    await until("Ada hears of him", async () => (await ada.text(".knocks")).includes(`Bob (${bob.account}) wants to come in`));
    if (pictures) await ada.run.picture(`${pictures}/knock.png`);
    await ada.press("Let in Bob"); await ada.see("Bob"); await bob.see("Ada"); same("the keyboard goes along", await bob.run("document.activeElement.id"), "place");
    same("nobody waits", await ada.text(".knocks"), "");
    // The room remembers it.
    await bob.press("Leave the room"); await bob.press("Join again"); await bob.enter(); await bob.see("Ada");
    // The page asks once, perhaps before the server has noticed that Ada is no longer in the room.
    await until("the list", async () => { await ada.go(site); await until("a room", async () => (await ada.text(".rooms")).includes("Standup")); return (await ada.text(".rooms")).includes("1 inside now"); });
    if (pictures) await ada.run.picture(`${pictures}/home.png`);
    await ada.press("Close Standup"); await ada.press("Close it");
    await until("Bob is told", async () => (await bob.text()).includes("The host has closed this room"));
    await ada.press("Sign out"); await until("signed out", async () => (await ada.text()).includes("Sign in to Roost"));
    return [ada, bob];
  },
  "a host refuses, mutes and removes": async () => {
    const ada = await Page.open(site, "Ada"), link = await ada.openRoom("Board", false); await ada.enter();
    const eve = await Page.open(link, "Eve"); await eve.enter();
    await ada.press("Refuse Eve"); await until("Eve is told", async () => (await eve.text()).includes("The host did not let you in"));
    await until("the old knock is gone", async () => (await ada.text(".knocks")) === "");
    await eve.enter(); await ada.press("Let in Eve"); await eve.see("Ada");
    same("Eve has no power", await eve.run(`document.querySelectorAll(".menu").length`), 0);
    await ada.choose("Eve", "Mute");
    await until("Eve is muted and knows", async () => (await eve.text(".notice")).includes("muted you") && await eve.run(`call.own.getAudioTracks()[0].enabled === false`));
    await until("Ada sees it", () => ada.run(`!!document.querySelector(".large .muted")`));
    await eve.press("Microphone"); await until("Eve speaks again", () => ada.run(`!document.querySelector(".large .muted")`));
    await ada.choose("Eve", "Remove");
    await until("Eve is out", async () => (await eve.text()).includes("removed you")); await until("alone", async () => (await ada.text()).includes("Nobody else"));
    await eve.enter(); await until("Eve has to ask", async () => (await ada.text(".knocks")).includes("Eve"));
    return [ada, eve];
  },
  "a screen takes the large place until it ends": async () => {
    const all = await meet("Ada", "Bob", "Cleo"), [ada, bob, cleo] = all;
    for (const page of all) await page.press("Microphone");
    const wide = () => ada.run(`document.querySelector(".large video")?.videoWidth / document.querySelector(".large video")?.videoHeight`);
    await cleo.press("Camera"); await cleo.press("Show your screen");
    await until("Cleo's screen", async () => { const all = await ada.tiles(); return all.some(([n, moves, large]) => n === "Cleo" && moves && large); });
    if (pictures) await ada.run.picture(`${pictures}/screen.png`);
    await bob.press("Microphone"); await sleep(1500); same("a speaker does not take its place", await ada.large(), "Cleo");
    await cleo.press("Show your screen"); await until("the speaker is large", async () => (await ada.large()) === "Bob");
    await cleo.press("Camera"); await ada.see("Cleo");
    return all;
  },
  "four people see each other, and whoever speaks is large": async () => {
    const all = await meet("Ada", "Bob", "Cleo", "Dan"), [ada, bob, cleo, dan] = all;
    for (const page of all) await page.press("Microphone");
    for (const speaker of [cleo, bob, dan]) {
      await speaker.press("Microphone");
      for (const page of all) if (page !== speaker) await until(`${page.name} sees ${speaker.name} large`, async () => { const [name, moves] = (await page.tiles()).find(([, , large]) => large); return name === speaker.name && moves; });
      if (pictures && speaker === bob) await ada.run.picture(`${pictures}/four.png`);
      await speaker.press("Microphone");
    }
    for (const page of all) same("tiles", (await page.tiles()).length, 4);
    return all;
  },
  "a camera that is off shows a name, and comes back": async () => {
    const [ada, bob] = await meet("Ada", "Bob");
    await bob.press("Camera");
    await until("only a name", async () => (await ada.run(`!!document.querySelector(".large .initials")`)));
    await bob.press("Camera"); await ada.see("Bob");
    return [ada, bob];
  },
  "words and hands reach everybody": async () => {
    const [ada, bob] = await meet("Ada", "Bob");
    await ada.press("Messages"); await ada.type(".chat input", "<b>Hello</b>"); await ada.submit(".chat input");
    await until("a count", async () => (await bob.text(".count")).startsWith("1"));
    await bob.press("Messages"); await until("the words", async () => (await bob.text("#words")).includes("<b>Hello</b>"));
    await bob.press("Raise your hand"); await until("a hand", async () => (await ada.text(".hands")).includes("Bob"));
    if (pictures) await ada.run.picture(`${pictures}/chat.png`);
    // It stays up when the connection breaks.
    await bob.run("call.link.socket.close()"); await until("away", async () => (await ada.text(".hands")) === ""); await until("the hand again", async () => (await ada.text(".hands")).includes("Bob"));
    await until("Bob knows it", () => bob.run(`document.querySelector('[aria-label="Raise your hand"]:not(:disabled)')?.getAttribute("aria-pressed") === "true"`));
    await bob.press("Raise your hand"); await until("no hand", async () => (await ada.text(".hands")) === "");
    // Also if it breaks before the server has answered.
    await bob.run(`(() => { document.querySelector('[aria-label="Raise your hand"]').click(); call.link.socket.close(); })()`);
    await until("away again", () => bob.run(`!!document.querySelector('[aria-label="Raise your hand"]:disabled')`)); await until("back again", () => bob.run(`!!document.querySelector('[aria-label="Raise your hand"]:not(:disabled)')`));
    await until("a hand that was cut off", async () => (await ada.text(".hands")).includes("Bob"));
    return [ada, bob];
  },
  "a long name in another script": async () => {
    const name = "名".repeat(40), [ada, long] = await meet("Ada", name);
    same("the whole name", await ada.large(), name);
    return [ada, long];
  },
  "leaving and coming back": async () => {
    const [ada, bob] = await meet("Ada", "Bob");
    await bob.press("Leave the room"); await until("alone", async () => (await ada.text()).includes("Nobody else is here"));
    same("the camera is off", await bob.run("call.own.getTracks().length"), 0);
    await bob.press("Join again"); await bob.enter(); await ada.see("Bob"); await bob.see("Ada");
    same("tiles", (await ada.tiles()).length, 2);
    return [ada, bob];
  },
  "a lost connection comes back by itself": async () => {
    const [ada, bob] = await meet("Ada", "Bob");
    await bob.press("Camera");
    // First only the socket, then only the pictures' connection.
    for (const cut of ["call.link.socket.close()", "call.again(call.link)"]) {
      await bob.run(`void ${cut}`); await until("a word about it", async () => (await bob.text(".notice")).includes("lost"));
      await until("connected again", async () => (await bob.text(".notice")) === "");
      await bob.see("Ada"); same("tiles", (await ada.tiles()).map(([n]) => n).sort(), ["Ada (you)", "Bob"]);
    }
    same("the camera stays off", await ada.run(`document.querySelectorAll(".large .initials").length`), 1);
    return [ada, bob];
  },
  "the server stops and starts in the middle of a call": async () => {
    const folder = mkdtempSync(join(tmpdir(), "roost-")), again = () => serve("127.0.0.1:8189", 7189, join(folder, "db")), home = "http://127.0.0.1:8189/";
    let second = await again();
    const ada = await Page.open(home, "Ada", { home }), link = await ada.openRoom("Weekly", false); await ada.enter();
    const bob = await Page.open(link, "Bob", { home }); await bob.enter(); await ada.press("Let in Bob"); await bob.see("Ada"); await ada.see("Bob");
    await bob.press("Microphone"); await stop(second);
    await until("both know", async () => (await ada.text(".notice")).includes("lost") && (await bob.text(".notice")).includes("lost"));
    second = await again();
    // Bob still has his session, and the room still knows him.
    await bob.see("Ada"); await ada.see("Bob"); same("Bob stays muted", await ada.run(`!!document.querySelector(".large .muted")`), true);
    for (const page of [ada, bob]) await page.run.close();
    await stop(second); rmSync(folder, { recursive: true });
    return [];
  },
  "a page that moves to another network": async () => {
    // Between the pages and the server stands what a router does: a port for each page,
    // which is a new one after `move`.
    const here = outside || "127.0.0.1", front = createSocket("udp4"), homes = new Map(); let own = await serve("127.0.0.1:8188", 7188, ":memory:", "--announce", `${here}:7187`);
    const home = "http://127.0.0.1:8188/", move = () => { for (const back of homes.values()) back.close(); homes.clear(); };
    front.on("message", (data, from) => {
      const key = from.address + from.port;
      if (!homes.has(key)) { const back = createSocket("udp4"); back.on("message", (reply) => front.send(reply, from.port, from.address)); homes.set(key, back); }
      homes.get(key).send(data, 7188, here);
    });
    await new Promise((done) => front.bind(7187, here, done));
    const ada = await Page.open(home, "Ada", { home }), link = await ada.openRoom("Train"); await ada.enter();
    const bob = await Page.open(link, "Bob", { home }); await bob.enter(); await ada.see("Bob"); await bob.see("Ada");
    move(); await sleep(1500); const began = Date.now(); await bob.see("Ada"); await ada.see("Bob");
    await until("no complaint left", async () => (await bob.text(".notice")) === "" && (await ada.text(".notice")) === "");
    // Alone nothing comes but reports. That is no reason to begin anew.
    await bob.press("Leave the room"); const same0 = await ada.run("window.peer0 = call.link.peer, true"); await sleep(7000); same("still the same connection", await ada.run("call.link.peer === peer0"), same0);
    for (const page of [ada, bob]) await page.run.close(); front.close(); move(); await stop(own);
    return [];
  },
  "a picked microphone is the one that is used": async () => {
    if (isFirefox) throw new Unsupported("has only one microphone");
    const ada = await Page.open(site, "Ada"); await ada.openRoom("Studio");
    const used = () => ada.run(`call.own.getAudioTracks()[0]?.getSettings().deviceId`), all = await until("a choice", () => ada.run(`(() => { const all = [...document.querySelectorAll("#pick-audio option")].map((o) => o.value); return all.length > 1 && all; })()`)), before = await used(), other = all.find((id) => id !== before);
    const pick = (id) => ada.run(`(() => { const s = document.querySelector("#pick-audio"); s.focus(); const o = [...s.options].find((o) => o.value === ${JSON.stringify(other)}); o.value = ${JSON.stringify(id)}; s.value = o.value; s.dispatchEvent(new Event("input", { bubbles: true })); o.value = ${JSON.stringify(other)}; return true; })()`);
    await pick(other); await until("the other one", async () => (await used()) === other); same("the list says so", await ada.run(`document.querySelector("#pick-audio").value`), other); same("the keyboard stays", await ada.run("document.activeElement.id"), "pick-audio");
    // One that has been unplugged meanwhile.
    await pick("gone"); await until("any microphone", async () => all.includes(await used()) && await ada.run("!call.wanted.audio"));
    await until("the list is right", async () => (await ada.run(`document.querySelector("#pick-audio").value`)) === await used());
    return [ada];
  },
  "no camera stays on after going away": async () => {
    const ada = await Page.open(site, "Ada"), live = () => ada.run(`call.own.getTracks().length + (window.given ?? []).filter((t) => t.readyState === "live").length`);
    // The browser takes a second to ask, or the server a second to answer.
    for (const slow of ["devices", "room"]) {
      await ada.go(site);
      await ada.run(`(() => { window.given = []; const wait = (what) => new Promise((done) => setTimeout(done, 800)).then(what), ask = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
        navigator.mediaDevices.getUserMedia = (wish) => (${slow === "devices"} ? wait(() => ask(wish)) : ask(wish)).then((s) => { given.push(...s.getTracks()); return s; });
        if (${slow === "room"}) { const send = XMLHttpRequest.prototype.send; XMLHttpRequest.prototype.send = function (body) { setTimeout(() => send.call(this, body), 800); }; } })()`);
      await ada.type("#title", "Quick"); await ada.submit("#title");
      await until("the room's address", () => ada.run(`location.pathname.startsWith("/m/")`)); await sleep(slow === "room" ? 50 : 300);
      await ada.run("history.back()"); await sleep(2200);
      same(`devices on after going back from a slow ${slow}`, await live(), 0); same("the page", await ada.text("h1"), "Hello, Ada");
    }
    return [ada];
  },
  "whoever signs out or lost the room is told, and does not try for ever": async () => {
    const [ada, bob, cleo] = await meet("Ada", "Bob", "Cleo"), code = await ada.run("call.link.code");
    await bob.run(`fetch("/api/session", { method: "DELETE" }).then((r) => r.status)`);
    await until("Bob is out", async () => (await bob.text()).includes("You have signed out")); await until("two are left", async () => (await ada.tiles()).length === 2);
    // Cleo is away while the room is closed.
    await cleo.run(`(() => { call.link.delay = 1500; call.link.socket.close(); })()`);
    await ada.run(`fetch("/api/rooms/${code}", { method: "DELETE" }).then((r) => r.status)`);
    await until("Cleo hears of it", async () => (await cleo.text()).includes("The host has closed this room")); same("no more tries", await cleo.run("call.link === null"), true);
    return [ada, bob, cleo];
  },
  "the server's refusals are said in words": async () => {
    const ada = await Page.open(site, "Ada");
    await ada.run(`fetch("/api/session", { method: "DELETE" }).then((r) => r.status)`);
    await ada.type("#title", "Late"); await ada.submit("#title"); await until("the door", async () => (await ada.text()).includes("Sign in to Roost"));
    for (let n = 0; n < 11; n++) await ada.run(`fetch("/api/session", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ name: "${ada.account}", password: "wrong horse" }) }).then((r) => r.status)`);
    await ada.type("#name", ada.account); await ada.type("#password", "wrong horse"); await ada.submit("#name");
    await until("a word about it", async () => (await ada.text()).includes("Too many tries"));
    return [ada];
  },
  "a camera that is blocked leaves the microphone": async () => {
    const ada = await Page.open(site, "Ada");
    await ada.run(`(() => { const ask = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices), query = navigator.permissions.query.bind(navigator.permissions);
      window.isBlocked = true; navigator.mediaDevices.getUserMedia = (wish) => isBlocked && wish.video ? Promise.reject(new DOMException("no", "NotAllowedError")) : ask(wish);
      navigator.permissions.query = (what) => isBlocked && what.name === "camera" ? Promise.resolve({ state: "denied" }) : query(what); })()`);
    await ada.openRoom("Voices"); await until("advice", async () => (await ada.text()).includes("The others will hear you"));
    const on = () => ada.run(`[...document.querySelectorAll(".mirror button")].map((b) => !b.disabled)`); same("microphone and camera", await on(), [true, false]);
    // Allowed after all.
    await ada.run("window.isBlocked = false"); await ada.press("Look for them again"); await until("both", async () => (await on()).every(Boolean)); same("no advice", (await ada.text()).includes("does not let"), false);
    return [ada];
  },
  "signing out while a room opens": async () => {
    const ada = await Page.open(site, "Ada"); await ada.openRoom("Slow"); await ada.press("Home"); await until("home", async () => (await ada.text(".rooms")).includes("Slow"));
    await ada.run(`(() => { const send = XMLHttpRequest.prototype.send, open = XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open = function (how, ...rest) { this.how = how; open.call(this, how, ...rest); }; XMLHttpRequest.prototype.send = function (body) { setTimeout(() => send.call(this, body), this.how === "DELETE" ? 1500 : 0); }; })()`);
    await ada.press("Sign out"); await ada.run(`document.querySelector(".rooms a").click()`); await until("the devices", () => ada.run("call.own.getTracks().length === 2"));
    await until("signed out", async () => (await ada.text()).includes("Sign in to Roost")); await sleep(200); same("devices on", await ada.run("call.own.getTracks().length"), 0);
    return [ada];
  },
  "a host notices and reaches everything in a small window": async () => {
    const all = await meet("Ada", "Bob", "Cleo"), [ada, , cleo] = all, link = await ada.run("location.href");
    same("the keyboard goes along", await ada.run("document.activeElement.id"), "place");
    // Whoever was sent away has to knock. What a finger would hit has to be the button itself.
    const hits = (name) => ada.run(`(() => { const b = [...document.querySelectorAll("button")].find((b) => (b.getAttribute("aria-label") ?? b.textContent.trim()) === ${JSON.stringify(name)}); if (!b) return "missing"; const r = b.getBoundingClientRect(), hit = [[.5, .5], [.1, .5], [.9, .5]].map(([x, y]) => document.elementFromPoint(r.left + r.width * x, r.top + r.height * y)); return hit.every((h) => h === b || b.contains(h)); })()`);
    // Without sound nobody changes places.
    for (const page of all) await page.press("Microphone"); await sleep(1000);
    const small = await ada.run(`document.querySelector(".small .menu button").getAttribute("aria-label")`);
    for (const [width, height] of [[1280, 720], [800, 600], [390, 780]]) {
      await ada.run.size(width, height); await sleep(200); await ada.press(small);
      await until(`Mute and Remove at ${width}`, async () => (await hits("Mute")) === true && (await hits("Remove")) === true); same("in the small tile", await ada.run(`!!document.querySelector(".small .choices")`), true);
      if (pictures) await ada.run.picture(`${pictures}/menu-${width}.png`);
      await ada.press(small);
    }
    await ada.choose("Cleo", "Remove"); await until("Cleo is out", async () => (await cleo.text()).includes("removed you")); await cleo.enter();
    await until("a word in the title", async () => (await ada.run("document.title")).startsWith("(1 waiting)")); same("said aloud", await ada.run(`[...document.querySelectorAll('[role="status"]')].some((e) => e.textContent.includes("Cleo wants to come in."))`), true);
    for (const [width, height] of [[1280, 720], [800, 600], [390, 780]]) {
      await ada.run.size(width, height); await sleep(200);
      for (const name of ["Let in Cleo", "Refuse Cleo", "Microphone", "Camera", "Show your screen", "Leave the room"]) same(`${name} at ${width}`, await hits(name), true);
      if (pictures) await ada.run.picture(`${pictures}/knock-${width}.png`);
    }
    return all;
  },
  "a muted page is not heard, whatever it does": async () => {
    const [ada, bob] = await meet("Ada", "Bob"); await until("Bob is heard", async () => (await ada.sound()) > 10);
    const meddle = () => bob.run("setInterval(() => { for (const t of call.own.getAudioTracks()) t.enabled = true; }, 20)");
    await meddle(); await ada.choose("Bob", "Mute"); await until("silence", async () => (await ada.sound()) === 0); same("still silent", await ada.sound(1500), 0);
    await bob.run("call.link.socket.close()"); await until("back again", async () => (await bob.text(".notice")).includes("muted you")); await ada.see("Bob"); same("silent after coming back", await ada.sound(1500), 0);
    await bob.press("Microphone"); await until("Bob is heard again", async () => (await ada.sound()) > 10);
    return [ada, bob];
  },
  "a camera that is off sends nothing": async () => {
    const ada = await Page.open(site, "Ada"); await ada.openRoom("Dark"); const on = (kind) => ada.run(`call.own.getTracks().find((t) => t.kind === "${kind}")?.enabled`);
    await ada.press("Camera"); await until("off in front of the room", async () => (await on("video")) === false); await ada.press("Microphone"); await until("silent as well", async () => (await on("audio")) === false);
    await ada.enter(); await until("inside", async () => (await ada.text()).includes("Nobody else is here")); same("both stay off", [await on("video"), await on("audio")], [false, false]);
    await ada.press("Camera"); await until("on", async () => (await on("video")) === true); await ada.press("Camera"); await until("off inside", async () => (await on("video")) === false);
    return [ada];
  },
  "sound and pictures that fail begin anew": async () => {
    const [ada, bob] = await meet("Ada", "Bob");
    await bob.run(`(() => { window.first = call.link.peer; Object.defineProperty(first, "connectionState", { get: () => "failed" }); first.onconnectionstatechange(); })()`);
    await until("another connection", () => bob.run(`call.link.peer && call.link.peer !== first && call.link.peer.connectionState === "connected"`)); await bob.see("Ada"); await ada.see("Bob");
    return [ada, bob];
  },
  "whoever waits gets no connection": async () => {
    const ada = await Page.open(site, "Ada"), link = await ada.openRoom("Board", false); await ada.enter(); const eve = await Page.open(link, "Eve"); await eve.enter(); await until("Eve waits", async () => (await eve.text()).includes("asked to let you in"));
    const answers = await eve.run(`(async () => { let count = 0; const { heard } = call; call.heard = function (link, message) { if (message.case === "answer") count++; return heard.call(this, link, message); };
      const peer = new RTCPeerConnection(); peer.addTransceiver("audio"); await peer.setLocalDescription(await peer.createOffer()); call.send({ case: "offer", data: { sdp: peer.localDescription.sdp } }); await new Promise((d) => setTimeout(d, 1200)); peer.close(); return count; })()`);
    same("answers", answers, 0); same("Ada is alone", (await ada.tiles()).length, 1);
    return [ada, eve];
  },
  "a host who is away presses nothing in vain": async () => {
    const [ada, bob] = await meet("Ada", "Bob"); await ada.press("More about Bob");
    await ada.run("(() => { call.link.delay = 2500; call.link.socket.close(); })()"); const isOff = (what) => ada.run(`[...document.querySelectorAll(".choices button")].find((b) => b.textContent === "${what}")?.disabled`);
    await until("both are off", async () => (await isOff("Mute")) && (await isOff("Remove")));
    await ada.press("Remove"); await until("Bob is out", async () => (await bob.text()).includes("removed you"));
    return [ada, bob];
  },
  "a server that cannot be reached": async () => {
    const ada = await Page.open(site, "Ada"); await ada.openRoom("Weekly"); await ada.press("Home"); await until("home", async () => (await ada.text(".rooms")).includes("Weekly"));
    await ada.run("(() => { const { send } = XMLHttpRequest.prototype; window.mend = () => { XMLHttpRequest.prototype.send = send; }; XMLHttpRequest.prototype.send = function () { setTimeout(() => this.dispatchEvent(new Event('error'))); }; })()");
    await ada.run(`document.querySelector(".rooms a").click()`); await until("a word about it", async () => (await ada.text()).includes("The server cannot be reached")); await ada.press("Try again"); await sleep(200); same("still", (await ada.text()).includes("cannot be reached"), true);
    await ada.run("mend()"); await ada.press("Try again"); await until("the lobby", async () => (await ada.text("h1")) === "Weekly");
    return [ada];
  },
  "a browser that holds back the sound": async () => {
    const ada = await Page.open(site, "Ada"), link = await ada.openRoom("Quiet"); await ada.enter(); const bob = await Page.open(link, "Bob");
    await bob.run("(() => { const { play } = HTMLMediaElement.prototype; window.held = 0; Audio.prototype.play = function () { return this instanceof HTMLAudioElement && !window.pressed ? (held++, Promise.reject(new DOMException('no', 'NotAllowedError'))) : play.call(this); }; })()");
    const isTold = async () => (await bob.text(".notice")).includes("holds back the sound");
    await bob.enter(); await until("a button", isTold); const held = await bob.run("held");
    // A press that did not help is not the end of it.
    await bob.press("Your browser holds back the sound. Press here to hear the others."); await until("it was tried", async () => (await bob.run("held")) > held); await until("still a button", isTold);
    await bob.run("window.pressed = true"); await bob.press("Your browser holds back the sound. Press here to hear the others.");
    await until("it plays", () => bob.run("call.link.sounds.length > 0 && call.link.sounds.every((s) => !s.paused)")); await until("no more to say", async () => (await bob.text(".notice")) === "");
    return [ada, bob];
  },
  "a small call is sharp": async () => {
    const all = await meet("Ada", "Bob"), [ada, bob] = all;
    const lines = () => bob.run(`document.querySelector(".large video")?.videoHeight`), rates = () => ada.run(`call.link.peer.camera.sender.getParameters().encodings.map((e) => e.maxBitrate)`);
    // Whether 1080 lines get through depends on how busy this machine is.
    await until("the sizes of a small call", async () => (await rates())[2] === 4500000, 45000); await until("720 lines or more", async () => (await lines()) >= (Number(process.env.LINES) || 720), 25000); same("what is sent", await rates(), [500000, 2500000, 4500000]);
    if (pictures) await bob.run.picture(`${pictures}/sharp.png`);
    // With five, everybody takes less.
    const link = await ada.run("location.href"); for (const name of ["Cleo", "Dan", "Eve"]) { const page = await Page.open(link, name); await page.enter(); all.push(page); await page.see("Ada"); }
    await until("the usual sizes", async () => (await rates())[2] === 2500000); await bob.see("Ada");
    await until("720 lines", async () => (await lines()) <= 720);
    return all;
  },
  "only what somebody watches is sent": async () => {
    const [ada, bob] = await meet("Ada", "Bob"), sent = () => ada.run(`call.link.peer.camera.sender.getParameters().encodings.filter((e) => e.active).map((e) => e.rid).join("")`);
    same("all at first", await sent(), "qhf"); await bob.see("Ada");
    await bob.press("Leave the room"); await until("only the small one for nobody", async () => (await sent()) === "q", 20000);
    await bob.press("Join again"); await bob.enter(); await bob.see("Ada"); await until("a larger one for Bob", async () => (await sent()).length > 1);
    await until("a larger picture", async () => (await bob.run(`document.querySelector(".large video")?.videoHeight`)) >= 360, 15000);
    return [ada, bob];
  },
  "bitrates stand on the pictures": async () => {
    const [ada, bob] = await meet("Ada", "Bob"), figures = (where) => ada.run(`[...document.querySelectorAll("${where} .figures")].map((one) => one.textContent)`);
    same("nothing at first", await figures(".tile"), []); await ada.press("Bitrates");
    // Those of Bob, and one line for each size of her own.
    await until("what comes", async () => /^\d+p · [\d.]+ [kM]bit\/s · \d+ fps/.test((await figures(".tile:not(.mine)"))[0])); await until("what goes", async () => (await figures(".mine"))[0]?.split("\n").filter((line) => /^\d+p · [\d.]+ [kM]bit/.test(line)).length > 1);
    // At the width of a small phone every button has room.
    same("the buttons fit", await ada.run(`(() => { const all = document.querySelectorAll(".room > .bar > *"); return all[0].getBoundingClientRect().left >= 0 && all[all.length - 1].getBoundingClientRect().right <= innerWidth; })()`), true);
    await ada.press("Bitrates"); await until("nothing again", async () => (await figures(".tile")).length === 0);
    return [ada, bob];
  },
  "a video stays in a small window": async () => {
    // Safari says no to a video without a picture. Bob's browser always says no.
    const ada = await Page.open(site, "Ada"), says = (page, answer) => page.run(`void (HTMLVideoElement.prototype.webkitSupportsPresentationMode = function () { return ${answer}; })`);
    await says(ada, "this.readyState > 0"); const bob = await Page.open(await ada.openRoom("Weekly"), "Bob"); await says(bob, "false");
    await ada.enter(); await bob.enter(); await ada.see("Bob"); await bob.see("Ada"); await until("no button for Bob", () => bob.run(`!document.querySelector(".float")`));
    // A test has no such window, and a press that a program makes does not count as one.
    await ada.run(`(() => { window.floated = []; Object.defineProperty(document, "pictureInPictureElement", { get: () => floated.at(-1) ?? null }); HTMLVideoElement.prototype.requestPictureInPicture = async function () { floated.push(this); }; document.exitPictureInPicture = async () => { floated.push(null); }; })()`);
    await ada.press("Small window"); same("the large one", await ada.run(`floated.length === 1 && floated[0] === document.querySelector(".large video")`), true);
    await ada.press("Small window"); same("and back", await ada.run("floated.length === 2 && floated[1] === null"), true);
    await bob.press("Camera"); await until("nothing to keep", () => ada.run(`!document.querySelector(".float")`));
    return [ada, bob];
  },
  "an iPhone lets go of the camera for the small window": async () => {
    const [ada, bob] = await meet("Ada", "Bob"), film = `call.own.getVideoTracks()`;
    await ada.run(`(() => { Object.defineProperty(navigator, "maxTouchPoints", { get: () => 5 }); HTMLVideoElement.prototype.webkitSupportsPresentationMode = () => true; let shown = null; Object.defineProperty(document, "pictureInPictureElement", { get: () => shown, configurable: true });
      window.old = ${film}[0]; window.peer0 = call.link.peer; HTMLVideoElement.prototype.requestPictureInPicture = async function () { if (window.refuses) throw new Error("no"); window.held = ${film}.length; shown = this; }; document.exitPictureInPicture = async () => { const video = shown; shown = null; video.dispatchEvent(new Event("leavepictureinpicture")); }; })()`);
    await ada.press("Small window"); same("let go before it opens", await ada.run(`[held, old.readyState]`), [0, "ended"]);
    await until("Bob sees that", () => bob.run(`!document.querySelector(".large video")`)); await until("a word", async () => (await ada.text(".notice")).includes("small window is open")); await until("Ada is heard", async () => (await bob.sound()) > 10);
    await ada.press("Small window"); await bob.see("Ada"); same("the same call", await ada.run("call.link.peer === peer0"), true); same("no more to say", await ada.text(".notice"), "");
    // One that was off stays off, and a camera that does not come at once is asked for again.
    await ada.press("Camera"); await ada.press("Small window"); await ada.run(`void (window.ask = navigator.mediaDevices.getUserMedia, navigator.mediaDevices.getUserMedia = async () => { throw new Error("no"); })`);
    await ada.press("Small window"); await until("a word about it", async () => (await ada.text(".notice")).includes("has not come back")); await ada.run("void (navigator.mediaDevices.getUserMedia = ask)"); await ada.press("Use them here");
    await until("back, but off", () => ada.run(`${film}.length === 1 && !${film}[0].enabled && call.why === null`)); await ada.press("Camera"); await bob.see("Ada");
    // A window that does not open costs nothing.
    await ada.run("void (window.refuses = true)"); await ada.press("Small window"); await until("the camera again", () => ada.run(`${film}.length === 1 && ${film}[0].enabled`)); await bob.see("Ada");
    return [ada, bob];
  },
  "a video that the browser pauses goes on": async () => {
    // Safari does this as the small window opens, and again each time it plays.
    const [ada, bob] = await meet("Ada", "Bob");
    await ada.run(`(() => { const video = document.querySelector(".large video"); window.pauses = 0; video.addEventListener("playing", () => { if (++pauses < 4) video.pause(); }); video.pause(); })()`);
    await until("it plays again", () => ada.run(`pauses === 4 && !document.querySelector(".large video").paused`)); await ada.see("Bob");
    return [ada, bob];
  },
  "a connection that never begins is begun anew": async () => {
    const ada = await Page.open(site, "Ada"), bob = await Page.open(await ada.openRoom("Weekly"), "Bob");
    await bob.run(`(() => { const heard = call.heard; window.lost = 0; call.heard = function (link, message) { if (message.case === "answer" && !lost++) return; return heard.call(this, link, message); }; })()`);
    await ada.enter(); await bob.enter(); await until("a second connection", () => bob.run("lost === 2 && call.link.peer.connectionState === 'connected'"), 20000); await ada.see("Bob"); await bob.see("Ada");
    return [ada, bob];
  },
  "another page takes the camera": async () => {
    // As Safari does it. The others never do, so this page pretends.
    const [ada, bob] = await meet("Ada", "Bob"); await ada.press("Camera"); await sleep(200);
    await ada.run("(() => { for (const t of call.own.getTracks()) Object.defineProperty(t, 'muted', { get: () => true }); window.lost = call.own.getTracks(); window.peer0 = call.link.peer; call.held(); })()");
    await until("a word about it", async () => (await ada.text(".notice")).includes("another page uses them")); await ada.press("Use them here");
    await until("no more to say", async () => (await ada.text(".notice")) === "");
    same("new ones, in the same call, and the camera still off", await ada.run("[call.own.getTracks().length, call.own.getTracks().some((t) => lost.includes(t)), lost.every((t) => t.readyState === 'ended'), call.link.peer === peer0, call.own.getVideoTracks()[0].enabled, call.own.getAudioTracks()[0].enabled]"), [2, false, true, true, false, true]);
    await ada.press("Camera"); await bob.see("Ada"); await until("Ada is heard", async () => (await bob.sound()) > 10);
    return [ada, bob];
  },
  "a remark does not hide what is wrong": async () => {
    const [ada, bob] = await meet("Ada", "Bob"); await bob.press("Leave the room");
    await ada.run(`navigator.clipboard.writeText = () => Promise.reject(new Error("no"))`); await ada.press("Copy the link");
    await until("the truth", async () => (await ada.text(".notice")).includes("does not let Roost copy. The link is http"));
    await ada.run(`navigator.clipboard.writeText = () => Promise.resolve()`); await ada.press("Copy the link"); await until("copied", async () => (await ada.text(".notice")) === "The link is copied.");
    await ada.run(`(() => { const t = call.own.getAudioTracks()[0]; t.stop(); call.gone(t); })()`);
    await until("the microphone", async () => (await ada.text(".notice")).includes("Your microphone is gone"));
    return [ada, bob];
  },
  "removed while away, with a screen shown": async () => {
    const [ada, bob] = await meet("Ada", "Bob"); await bob.press("Show your screen"); await until("the screen", () => bob.run("!!call.screen"));
    const id = await ada.run(`Number(document.querySelector(".large .tile").dataset.person)`);
    await bob.run(`(() => { window.shown = call.screen; call.link.delay = 1500; call.link.socket.close(); })()`); await until("away", async () => (await ada.tiles()).length === 1);
    await ada.run(`call.send({ case: "remove", data: { id: ${id} } })`);
    await until("Bob is told", async () => (await bob.text()).includes("The host has removed you from the room")); await until("the screen is off", () => bob.run(`call.screen === null && shown.readyState === "ended"`));
    await ada.press("Let in Bob"); await bob.see("Ada"); same("not shown again", await bob.run("call.screen === null"), true);
    // Signing out elsewhere leads to the door, and from there back here.
    await bob.run(`fetch("/api/session", { method: "DELETE" }).then((r) => r.status)`); await bob.press("Sign in"); await until("the door", async () => (await bob.text()).includes("Sign in to Roost"));
    await bob.type("#name", bob.account); await bob.type("#password", "correct horse battery"); await bob.submit("#name"); await until("the lobby", async () => (await bob.text("h1")) === "Weekly");
    return [ada, bob];
  },
  "a phone's screen has room for everything": async () => {
    const all = await meet("Ada", "Bob"), [ada] = all;
    await ada.run.size(390, 780); await sleep(300);
    same("nothing sticks out", await ada.run("document.documentElement.scrollWidth <= innerWidth && document.documentElement.scrollHeight <= innerHeight"), true);
    if (pictures) await ada.run.picture(`${pictures}/phone.png`);
    return all;
  },
  "who refuses the camera can still watch": async () => {
    const ada = await Page.open(site, "Ada"), link = await ada.openRoom("Talk"); await ada.enter();
    const eve = await Page.open(link, "Eve", { from: blocked });
    await until("advice", async () => (await eve.text()).includes("does not let Roost use your camera"));
    await eve.enter(); await eve.see("Ada"); await until("Eve's name", async () => (await ada.large()) === "Eve");
    return [ada, eve];
  },
  "a link leads to its room after signing in": async () => {
    const ada = await Page.open(site, "Ada"), link = await ada.openRoom("Planning");
    const bob = await Page.open(link, "Bob", { isSignedIn: false });
    await until("the door", async () => (await bob.text()).includes("Sign in to Roost"));
    await bob.type("#name", ada.account); await bob.type("#password", "wrong horse"); await bob.submit("#name");
    await until("a word about it", async () => (await bob.text()).includes("do not belong together"));
    await bob.type("#password", "correct horse battery"); await bob.submit("#name");
    await until("the lobby", async () => (await bob.text("h1")) === "Planning");
    return [ada, bob];
  },
  "a room that is not there": async () => {
    const ada = await Page.open(site + "m/abc-defg-hij", "Ada");
    await until("a word about it", async () => (await ada.text()).includes("no such room"));
    return [ada];
  },
};

let failed = 0;
const waiting = Array.from({ length: Number(process.env.TIMES ?? 1) }, () => Object.entries(scenarios).filter(([name]) => name.includes(only))).flat();
await Promise.all([1, 2, 3].map(async () => {
  for (let next; (next = waiting.shift()); ) {
    const [name, scenario] = next, began = Date.now();
    try { for (const page of await scenario()) await page.run.close(); console.log(`ok   ${name} (${((Date.now() - began) / 1000).toFixed(1)} s)`); }
    catch (error) { if (error instanceof Unsupported) { console.log(`skip ${name}: this browser ${error.message}`); continue; } failed++; console.log(`FAIL ${name}: ${error.message} at line ${[...error.stack.matchAll(/\.mjs:(\d+)/g)].map(([, line]) => line).filter((line, at, all) => at < all.length - 2).at(-1)}`); for (const page of error.pages ?? []) console.log("  ", page.name, await page.run(`(async () => JSON.stringify([document.body.innerText.slice(0, 120), call.link?.peer?.connectionState, document.querySelector(".notice")?.innerText, [...document.querySelectorAll(".tile")].map((t) => t.innerText + "/" + t.querySelector("roost-video")?.getAttribute("place") + "/" + t.querySelector("video")?.videoWidth), [...call.places[0].getTracks()].map((t) => t.muted), await call.link.peer.getStats().then((all) => [...all.values()].filter((one) => one.type === "inbound-rtp" && one.kind === "video").map((one) => [one.packetsReceived, one.framesDecoded, one.pliCount]))]))()`).catch((e) => e.message)); }
  }
}));
await Promise.all([browser.close(), blocked?.close()]);
if (server.exitCode !== null) { failed++; console.log("THE SERVER ENDED", log.slice(-2000)); } else {
  await stop(server).catch((error) => { failed++; console.log(error.message); });
}
process.exit(failed ? 1 : 0);

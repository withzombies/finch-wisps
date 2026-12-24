// People who mean harm, against the real server, and what the others notice. From the
// root, after `finch build --release -p roost`. Add part of a name to run one alone.
import { execFileSync, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { request } from "node:http";

const at = "127.0.0.1:8194", site = `http://${at}`, only = process.argv[2] ?? "", sleep = (ms) => new Promise((d) => setTimeout(d, ms));
const server = spawn("target/release/roost", ["--listen", at, "--media", "127.0.0.1:7194", "--database", ":memory:"], { stdio: ["ignore", "ignore", "pipe"] });
let log = ""; server.stderr.on("data", (d) => { log = (log + d).slice(-20000); });
while (!(await fetch(site).then((r) => r.ok, () => false))) await sleep(100);
const post = (path, body, Cookie = "") => fetch(site + path, { method: "POST", headers: { Origin: site, "Content-Type": "application/json", Cookie }, body: JSON.stringify(body) });
let count = 0;
const account = async (shown) => (await post("/api/accounts", { name: `s${++count}`, shown, password: "correct horse battery" })).headers.get("set-cookie").split(";")[0];
const room = async (Cookie, isOpen = true) => (await (await post("/api/rooms", { title: "Room", isOpen }, Cookie)).json()).code;
const until = async (what, look, ms = 8000) => { const end = Date.now() + ms; while (Date.now() < end) { const got = look(); if (got) return got; await sleep(20); } throw new Error(`never happened: ${what}`); };
const check = (what, isTrue) => { if (!isTrue) throw new Error(what); };

const enter = async (Cookie, code, page = randomBytes(16).toString("hex")) => {
  const socket = new WebSocket(`ws://${at}/m/${code}/socket`, { headers: { Cookie } }), me = { socket, news: [], isOpen: true };
  me.say = (name, data) => socket.send(JSON.stringify({ case: name, data }));
  me.heard = (name) => me.news.filter((m) => m.case === name).map((m) => m.data);
  socket.onmessage = ({ data }) => me.news.push(JSON.parse(data)); socket.onclose = ({ code, reason }) => { Object.assign(me, { isOpen: false, code, reason }); };
  await new Promise((done, fail) => { socket.onopen = done; socket.onerror = () => fail(new Error("no socket")); });
  me.say("hello", { page, microphone: true, camera: true });
  await until("an answer to the hello", () => me.news.length > 0 || !me.isOpen);
  return me;
};
const memory = () => Number(execFileSync("ps", ["-o", "rss=", "-p", String(server.pid)]).toString()) / 1024;

const scenarios = {
  "one page that floods the room": async () => {
    const [a, b] = [await account("Ada"), await account("Mallory")], code = await room(a);
    const ada = await enter(a, code), bob = await enter(await account("Bob"), code), mallory = await enter(b, code);
    for (let n = 0; n < 5000 && mallory.isOpen; n++) { mallory.say("say", { text: "x".repeat(900) }); mallory.say("hand", { isUp: n % 2 === 0 }); if (n % 1000 === 0) await sleep(1); }
    await sleep(1500);
    check("Ada was thrown out", ada.isOpen); check("Bob was thrown out", bob.isOpen);
    const began = Date.now(); bob.say("say", { text: "are you there?" });
    await until("Bob's words", () => ada.heard("said").some((m) => m.text === "are you there?"));
    check(`everybody got ${ada.heard("said").length} messages`, ada.heard("said").length < 200);
    return `Ada got ${ada.heard("said").length} messages, and Bob's after ${Date.now() - began} ms`;
  },
  "who is not a host plays one": async () => {
    const a = await account("Ada"), code = await room(a, false), ada = await enter(a, code), m = await account("Mallory"), mallory = await enter(m, code);
    check("not waiting", mallory.news[0].case === "waiting");
    const [knock] = ada.heard("knocks").at(-1).people;
    mallory.say("admit", { id: knock.id, isWelcome: true }); mallory.say("say", { text: "psst" }); mallory.say("remove", { id: 1 }); mallory.say("mute", { id: 1 });
    await sleep(300); check("let herself in", mallory.heard("welcome").length === 0); check("was heard", ada.heard("said").length === 0); check("Ada is gone", ada.isOpen && ada.heard("muted").length === 0);
    ada.say("admit", { id: knock.id, isWelcome: true }); await until("inside", () => mallory.heard("welcome").length > 0);
    mallory.say("remove", { id: 1 }); mallory.say("mute", { id: 1 }); await sleep(300); check("had power inside", ada.isOpen && ada.heard("muted").length === 0);
  },
  "what makes no sense ends only that page": async () => {
    const a = await account("Ada"), code = await room(a), ada = await enter(a, code), m = await account("Mallory");
    for (const nonsense of ["", "{", "[]", "null", '{"case":"say"}', '{"case":"hello","data":{}}', '{"case":"offer","data":{"sdp":"v=0"}}', "x".repeat(200000), '{"case":"mute","data":{"id":99999999999999999999}}', "[".repeat(50000)]) {
      const mallory = await enter(m, code); mallory.socket.send(nonsense); await until(`the end after ${nonsense.slice(0, 30)}`, () => !mallory.isOpen); check(`it ended with ${mallory.code}`, mallory.code === 4400 || mallory.code === 4409 || mallory.code === 1009);
    }
    check("Ada is gone", ada.isOpen); check("somebody is left", ada.heard("person").length === ada.heard("left").length);
  },
  "sockets that never say hello": async () => {
    const m = await account("Mallory"), code = await room(m), Cookie = m;
    const all = Array.from({ length: 1100 }, () => { const one = { isOpen: true }; one.socket = new WebSocket(`ws://${at}/m/${code}/socket`, { headers: { Cookie } }); one.socket.onclose = () => { one.isOpen = false; }; return one; });
    await sleep(1500);
    check("the server is stuck", await Promise.race([fetch(site).then((r) => r.ok), sleep(3000).then(() => false)]));
    const left = all.filter((one) => one.isOpen).length; check(`${left} are still there`, left <= 10);
    await until("the last ones are gone", () => all.every((one) => !one.isOpen), 12000);
    return `${left} of 1,100 stayed, for ten seconds`;
  },
  "a room that was closed before the hello": async () => {
    const a = await account("Ada"), code = await room(a), m = await account("Mallory");
    const socket = new WebSocket(`ws://${at}/m/${code}/socket`, { headers: { Cookie: m } }), news = []; socket.onmessage = ({ data }) => news.push(JSON.parse(data)); await new Promise((d) => { socket.onopen = d; });
    check("not closed", (await fetch(`${site}/api/rooms/${code}`, { method: "DELETE", headers: { Origin: site, Cookie: a } })).status === 204);
    socket.send(JSON.stringify({ case: "hello", data: { page: "0".repeat(32), microphone: true, camera: true } }));
    const { code: end, reason } = await new Promise((done) => { socket.onclose = done; }); check(`got ${end} ${reason}`, end === 4410 && reason === "the host has closed this room");
  },
  "a program that signs out and stays": async () => {
    const a = await account("Ada"), code = await room(a), ada = await enter(a, code), b = await account("Bob");
    // It answers nothing, not even the wish to close.
    const socket = await new Promise((done) => request({ host: "127.0.0.1", port: 8194, path: `/m/${code}/socket`, headers: { Cookie: b, Connection: "Upgrade", Upgrade: "websocket", "Sec-WebSocket-Version": 13, "Sec-WebSocket-Key": randomBytes(16).toString("base64") } }).on("upgrade", (_, socket) => done(socket)).end());
    const say = (name, data) => { const text = Buffer.from(JSON.stringify({ case: name, data }).padEnd(200)); socket.write(Buffer.concat([Buffer.from([0x81, 0xfe, text.length >> 8, text.length & 255, 0, 0, 0, 0]), text])); };
    socket.on("error", () => {}); socket.resume(); say("hello", { page: "b".repeat(32), microphone: true, camera: true });
    await until("Bob", () => ada.heard("person").some((p) => p.person.name === "Bob"));
    await fetch(`${site}/api/session`, { method: "DELETE", headers: { Origin: site, Cookie: b } });
    await until("Bob is out", () => ada.heard("left").length === 1); say("say", { text: "still here" }); await sleep(300);
    check("Bob was heard", ada.heard("said").length === 0); socket.destroy();
  },
  "an old connection that ends late": async () => {
    const a = await account("Ada"), code = await room(a), ada = await enter(a, code), b = await account("Bob"), page = "c".repeat(32);
    const old = await enter(b, code, page), bob = await enter(b, code, page); old.say("say", { text: "from before" }); await sleep(200); old.socket.close(); await sleep(500);
    bob.say("say", { text: "from now" }); await until("Bob", () => ada.heard("said").length > 0);
    check("the old one spoke", ada.heard("said").length === 1 && ada.heard("said")[0].text === "from now"); check("Bob was thrown out", bob.isOpen && ada.heard("left").length === 1);
  },
  "whoever was sent away is remembered": async () => {
    const a = await account("Ada"), code = await room(a, false), e = await account("Eve"), ada = await enter(a, code), eve = await enter(e, code), knock = ada.heard("knocks").at(-1).people[0];
    ada.say("admit", { id: knock.id, isWelcome: true }); await until("inside", () => eve.heard("welcome").length > 0);
    const people = async (Cookie) => (await (await fetch(`${site}/api/rooms/${code}`, { headers: { Cookie } })).json()).people; check("a guest counts heads", await people(e) === 0 && await people(a) === 2);
    ada.say("remove", { id: knock.id }); await until("out", () => !eve.isOpen); ada.socket.close(); await until("empty", () => !ada.isOpen); await sleep(300); check("somebody is left", await people(a) === 0);
    // The room has been forgotten, and only the database knows.
    const again = await enter(e, code); check(`got ${again.news[0].case}`, again.news[0].case === "waiting"); again.socket.close();
  },
  "words that are too long": async () => {
    const a = await account("Ada"), code = await room(a), ada = await enter(a, code), bob = await enter(await account("Bob"), code);
    bob.say("say", { text: "x".repeat(3001) }); bob.say("say", { text: "   " }); bob.say("say", { text: "名".repeat(1000) }); await until("the longest", () => ada.heard("said").length > 0); await sleep(200);
    check("more than that", ada.heard("said").length === 1 && ada.heard("said")[0].text.length === 1000); for (const one of [ada, bob]) one.socket.close();
  },
  "guessing behind a proxy": async () => {
    const second = spawn("target/release/roost", ["--listen", "127.0.0.1:8195", "--media", "127.0.0.1:7195", "--database", ":memory:", "--public-address", "https://127.0.0.1:8195", "--trusted-proxies", "127.0.0.1"], { stdio: "ignore" }), there = "http://127.0.0.1:8195";
    try {
      while (!(await fetch(there).then((r) => r.ok, () => false))) await sleep(50);
      const guess = async (from) => (await fetch(`${there}/api/session`, { method: "POST", headers: { Origin: "https://127.0.0.1:8195", "X-Forwarded-For": from, "X-Forwarded-Proto": "https", "Content-Type": "application/json" }, body: "{}" })).status;
      // 200 at once, and a few more for the time that this takes.
      const all = []; while (all.length < 400 && all.at(-1) !== 429) all.push(await guess("203.0.113.7")); check(`the first got ${all[0]}, the last ${all.at(-1)}`, all.length > 200 && all[0] === 422 && all.at(-1) === 429);
      const other = await guess("203.0.113.8"); check(`somebody else got ${other}`, other === 422);
    } finally { second.kill("SIGKILL"); }
  },
  "many who knock": async () => {
    const a = await account("Ada"), code = await room(a, false), ada = await enter(a, code), m = await account("Mallory");
    const all = await Promise.all(Array.from({ length: 80 }, () => enter(m, code)));
    check("no limit", all.some((one) => one.code >= 4400)); check("Ada is gone", ada.isOpen);
    const bob = await enter(await account("Bob"), code);
    check("Bob was shut out", bob.news[0].case === "waiting");
    const [first] = (await until("Bob's name", () => { const now = ada.heard("knocks").at(-1).people; return now.length === 6 && now; }));
    ada.say("admit", { id: first.id, isWelcome: false });
    await until("all refused at once", () => all.every((one) => !one.isOpen || one.code >= 4400));
    check("Bob had to go as well", bob.isOpen);
  },
  "memory after much coming and going": async () => {
    const a = await account("Ada"), code = await room(a), marks = [], crowd = await Promise.all(Array.from({ length: 8 }, () => account("Crowd")));
    for (let round = 0; round < 40; round++) {
      const all = await Promise.all(Array.from({ length: 40 }, (_, n) => enter(crowd[n % 8], code)));
      for (const one of all) { one.say("say", { text: "x".repeat(500) }); one.say("hand", { isUp: true }); }
      await sleep(30); for (const one of all) one.socket.close(); await until("all gone", () => all.every((one) => !one.isOpen));
      if (round % 8 === 7) marks.push(memory());
    }
    check(`it grows: ${marks.map((n) => n.toFixed(0))} MB`, marks.at(-1) < marks[1] * 1.15);
    return marks.map((n) => n.toFixed(0) + " MB").join(", ");
  },
};
let failed = 0;
for (const [name, scenario] of Object.entries(scenarios)) {
  if (!name.includes(only)) continue;
  try { const note = await scenario(); console.log(`ok   ${name}${note ? ": " + note : ""}`); } catch (error) { failed++; console.log(`FAIL ${name}: ${error.message}`); }
  if (server.exitCode !== null) { console.log("THE SERVER ENDED", log.slice(-1500)); process.exit(1); }
}
// Whatever was done to it, it stops soon. Open requests get five seconds to finish.
const ending = Date.now(), ended = new Promise((done) => server.on("exit", done)); server.kill("SIGTERM");
if (await Promise.race([ended, sleep(8000).then(() => "late")]) !== 0) { failed++; console.log("FAIL the server does not stop", log.slice(-500)); server.kill("SIGKILL"); }
else console.log(`ok   the server stopped after ${Date.now() - ending} ms`);
process.exit(failed ? 1 : 0);

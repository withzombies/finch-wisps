// Fifty people in one room of the real server: `node many.mjs [people] [seconds]
// [rounds]`. After each round all of them leave, and the memory says whether something
// stays behind. The load generator of spike/call plays them, and this file opens a socket for each. From
// the root, after `finch build --release -p roost` and `cargo build --release --bin load`
// in spike/call/rtc.
import { execFileSync, spawn } from "node:child_process";
import { createServer } from "node:http";
import { randomBytes } from "node:crypto";

const people = Number(process.argv[2] ?? 50), seconds = Number(process.argv[3] ?? 16), rounds = Number(process.argv[4] ?? 1);
const at = "127.0.0.1:8192", site = `http://${at}`, sleep = (ms) => new Promise((d) => setTimeout(d, ms));
const server = spawn("target/release/roost", ["--listen", at, "--media", "127.0.0.1:7192", "--database", ":memory:"], { stdio: ["ignore", "ignore", "pipe"] });
let log = ""; server.stderr.on("data", (d) => { log += d; });
// Whatever ends this file must not leave a server behind, which the next run would talk to.
process.on("exit", () => server.kill("SIGKILL"));
while (!(await fetch(site).then((r) => r.ok, () => false))) { if (server.exitCode !== null) throw new Error("the server did not start: " + log); await sleep(100); }
const post = (path, body, headers) => fetch(site + path, { method: "POST", headers: { Origin: site, "Content-Type": "application/json", ...headers }, body: JSON.stringify(body) });
// An account may have ten pages.
const Cookies = await Promise.all(Array.from({ length: Math.ceil(people / 10) }, async (_, n) => (await post("/api/accounts", { name: `many${n}`, shown: `Many ${n}`, password: "correct horse battery" })).headers.get("set-cookie").split(";")[0]));
const { code } = await (await post("/api/rooms", { title: "Everybody", isOpen: true }, { Cookie: Cookies[0] })).json();

const sockets = [], heard = {}; let closed = 0, bytes = 0;
const join = (sdp) => new Promise((done, fail) => {
  const socket = new WebSocket(`ws://${at}/m/${code}/socket`, { headers: { Cookie: Cookies[Math.floor(sockets.length / 10)] } }); sockets.push(socket);
  const say = (name, data) => socket.send(JSON.stringify({ case: name, data }));
  socket.onopen = () => { say("hello", { page: randomBytes(16).toString("hex"), microphone: true, camera: true }); say("offer", { sdp }); };
  socket.onmessage = ({ data }) => {
    const message = JSON.parse(data); heard[message.case] = (heard[message.case] ?? 0) + 1; bytes += data.length;
    if (message.case === "answer") done(message.data.sdp);
    if (message.case === "refused") fail(new Error(message.data.reason));
  };
  socket.onclose = () => { closed++; };
});
const door = createServer((req, res) => {
  let body = ""; req.on("data", (d) => { body += d; });
  req.on("end", () => join(body).then((sdp) => res.end(sdp), (error) => { console.log("REFUSED", error.message); res.statusCode = 500; res.end(); }));
}).listen(8193, "127.0.0.1");

const used = () => { const [time, rss] = execFileSync("ps", ["-o", "time=,rss=", "-p", String(server.pid)]).toString().trim().split(/\s+/), [m, s] = time.split(":"); return [m * 60 + Number(s), rss / 1024]; };
const load = () => spawn("apps/roost/spike/call/rtc/target/release/load", ["127.0.0.1:8193", people, seconds, 6].map(String), { stdio: "inherit" });
for (let round = 1; round <= rounds; round++) {
  closed = 0;
  const running = load(), over = new Promise((d) => running.on("exit", d));
  await sleep(seconds * 500); const [a] = used(); await sleep(6000); const [b, memory] = used();
  console.log(`server: ${((b - a) / 6).toFixed(2)} cores, ${memory.toFixed(0)} MB; ${closed} sockets closed early`);
  await over;
  for (const socket of sockets.splice(0)) socket.close();
  // Whoever is gone without a word is forgotten after a while.
  if (rounds > 1) { await sleep(20000); console.log(`round ${round}, everybody gone: ${used()[1].toFixed(0)} MB`); }
}
console.log(`news over the sockets: ${(bytes / 1000).toFixed(0)} KB`, heard);
door.close(); door.closeAllConnections(); await sleep(500);
const ended = new Promise((d) => server.on("exit", d)), asked = Date.now(); server.kill("SIGTERM"); await Promise.race([ended, sleep(8000)]); console.log(`the server stopped after ${Date.now() - asked} ms`);
if (server.exitCode !== 0) { console.log("the server ended with", server.exitCode, log.slice(-1500)); process.exit(1); }
process.exit(0);

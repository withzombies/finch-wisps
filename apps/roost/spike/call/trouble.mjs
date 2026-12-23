// Ten people meet while strangers do everything they can without an invitation.
import { spawn, execFileSync } from "node:child_process";
import { createSocket } from "node:dgram";
import { randomBytes } from "node:crypto";
const sleep = (ms) => new Promise((done) => setTimeout(done, ms)), http = "http://127.0.0.1:8099";
const server = spawn("target/release/call", ["127.0.0.1:8099", "127.0.0.1:8098"], { stdio: "ignore" });
let ended; server.on("exit", (code, signal) => { ended = `${code} ${signal}`; });
const memory = () => Math.round(execFileSync("ps", ["-o", "rss=", "-p", server.pid]) / 1024);
await sleep(500);
let offers = 0, answered = {}, packets = 0, going = true;
const udp = createSocket("udp4"); udp.on("error", () => {});
const check = (name) => { const user = Buffer.from(`${name}:x`), size = Math.ceil(user.length / 4) * 4, b = Buffer.alloc(24 + size); b.writeUInt16BE(1, 0); b.writeUInt16BE(4 + size, 2); b.writeUInt32BE(0x2112a442, 4); b.writeUInt16BE(6, 20); b.writeUInt16BE(user.length, 22); user.copy(b, 24); return b; };
const flood = async () => { while (going) {
  for (const b of [randomBytes(3000), randomBytes(1200), randomBytes(1), Buffer.alloc(0), check("nobody"), check("a".repeat(900)), Buffer.concat([check("x").subarray(0, 22), Buffer.from([255, 255])]), Buffer.concat([Buffer.from([0x80, 111]), randomBytes(200)]), Buffer.concat([Buffer.from([22, 254, 253]), randomBytes(200)])]) { udp.send(b, 8098, "127.0.0.1"); packets++; }
  await sleep(1);
} };
const good = `v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=group:BUNDLE 0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\nc=IN IP4 0.0.0.0\r\na=ice-ufrag:abcd\r\na=ice-pwd:abcdefghijklmnopqrstuvwx\r\na=fingerprint:sha-256 ${Array(32).fill("AB").join(":")}\r\na=setup:actpass\r\na=mid:0\r\na=sendrecv\r\na=rtcp-mux\r\na=rtpmap:111 opus/48000/2\r\n`;
const offer = async () => { while (going) {
  const cut = good.slice(0, Math.floor(Math.random() * good.length)), swapped = good.replace("111", String(Math.floor(Math.random() * 300)));
  for (const body of ["", "x", cut, swapped, good.replace("a=mid:0", "a=mid:" + "9".repeat(500)), good]) {
    const status = await fetch(http + "/join", { method: "POST", body }).then((r) => r.status, (e) => e.cause?.code ?? "error");
    answered[status] = (answered[status] ?? 0) + 1; offers++;
  }
  await sleep(50);
} };
const report = []; const load = spawn("rtc/target/release/load", ["127.0.0.1:8099", "10", "12", "4"]); load.stdout.on("data", (d) => report.push(d));
await sleep(3000); const before = memory();
const strangers = [flood(), offer()];
await new Promise((done) => load.on("exit", done));
going = false; await Promise.all(strangers);
console.log(report.join("").trimEnd());
console.log(`${packets} bad packets, ${offers} offers from people who then vanish or never were: ${JSON.stringify(answered)}`);
const size = async () => (await fetch(http + "/size")).text();
console.log(`server ${ended ? "ENDED " + ended : "alive"}, ${before} MB before, ${memory()} MB after, ${await size()}`);
await sleep(20000);
console.log(`after 20 s: ${await size()}, ${memory()} MB`);
udp.close();
// Many at the same moment, and then one who has to get in.
const burst = await Promise.all(Array.from({ length: 400 }, () => fetch(http + "/join", { method: "POST", body: good }).then((r) => r.status, () => "error")));
const later = await fetch(http + "/join", { method: "POST", body: good, signal: AbortSignal.timeout(5000) }).then((r) => r.status, (e) => e.name);
console.log(`400 at once: ${JSON.stringify(Object.groupBy(burst, String), (k, v) => Array.isArray(v) ? v.length : v)}, one later: ${later}`);
// A second server cannot have the same port, and has to say so.
let twice; try { execFileSync("target/release/call", ["127.0.0.1:8099", "127.0.0.1:0"], { stdio: "ignore", timeout: 5000 }); twice = "SAID NOTHING"; } catch (e) { twice = e.status; }
const asked = Date.now(); server.kill("SIGTERM"); while (!ended && Date.now() - asked < 20000) await sleep(20);
console.log(`second server on the port exits with ${twice}; with ${burst.length} waiting it stops after ${ended ? Date.now() - asked + " ms" : "NEVER"} (${ended})`);
if (!ended) server.kill("SIGKILL");

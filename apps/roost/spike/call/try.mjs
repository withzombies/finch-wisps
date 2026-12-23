// Real Chrome: one page with a fake camera, some that watch.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
const watchers = Number(process.argv[2] ?? 1), seconds = Number(process.argv[3] ?? 8), layers = process.argv[4];
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const work = mkdtempSync(join(tmpdir(), "roost-"));
const server = spawn("target/release/call", layers ? [layers] : [], { stdio: ["ignore", "inherit", "inherit"] });
const chrome = spawn("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${work}`, "--no-first-run", "--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream", "--autoplay-policy=no-user-gesture-required", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
try {
  const endpoint = await new Promise((done) => { let log = ""; chrome.stderr.on("data", (d) => { log += d; const f = log.match(/ws:\/\/\S+/); if (f) done(f[0]); }); });
  const wire = new WebSocket(endpoint); await new Promise((done) => { wire.onopen = done; });
  let calls = 0; const waiting = new Map();
  wire.onmessage = ({ data }) => { const m = JSON.parse(data); if (m.id) { waiting.get(m.id)(m); waiting.delete(m.id); } };
  const call = (method, params = {}, sessionId) => new Promise((done, fail) => { waiting.set(++calls, (m) => m.error ? fail(new Error(m.error.message)) : done(m.result)); wire.send(JSON.stringify({ id: calls, method, params, sessionId })); });
  const open = async () => {
    const { targetId } = await call("Target.createTarget", { url: "http://127.0.0.1:8099/", newWindow: true });
    const { sessionId } = await call("Target.attachToTarget", { targetId, flatten: true });
    const run = async (expression) => { const r = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true }, sessionId); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text); return r.result.value; };
    for (;;) { if (await run("typeof window.start === 'function'")) break; await sleep(50); }
    return run;
  };
  await sleep(500);
  const sender = await open(); await sender(layers ? `start("layers")` : "start(true)"); await sleep(1500);
  const all = []; for (let n = 0; n < watchers; n++) { const w = await open(); await w("start(false)"); all.push(w); }
  await sleep(seconds * 1000);
  for (const w of all) console.log(JSON.stringify(await w("numbers()")));
  console.log("sender", await sender(`(async()=>{for(const s of (await pc.getStats()).values()) if(s.type==="outbound-rtp"&&s.kind==="video") return JSON.stringify({w:s.frameWidth,fps:s.framesPerSecond,sent:s.framesSent,why:s.qualityLimitationReason,plis:s.pliCount})})()`));
} finally { chrome.kill("SIGKILL"); server.kill("SIGTERM"); await sleep(300); rmSync(work, { recursive: true, force: true }); }

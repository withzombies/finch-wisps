// Chrome over its debugging pipe, so that it may also run in another network
// namespace or on another machine.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
export const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const usual = { darwin: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", linux: "chrome" }[process.platform];

export const launch = async (site, before = []) => {
  const work = mkdtempSync(join(tmpdir(), "roost-"));
  const command = [...before, process.env.CHROME ?? usual, "--headless=new", "--remote-debugging-pipe", `--user-data-dir=${work}`, "--no-first-run", "--no-sandbox",
    `--unsafely-treat-insecure-origin-as-secure=${site}`, "--autoplay-policy=no-user-gesture-required", "--disable-background-timer-throttling",
    "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows", "about:blank"];
  const chrome = spawn(command[0], command.slice(1), { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });
  let calls = 0, rest = ""; const waiting = new Map();
  chrome.stdio[4].on("data", (data) => {
    const parts = (rest + data).split("\0"); rest = parts.pop();
    for (const part of parts) { const m = JSON.parse(part); if (m.id) { waiting.get(m.id)?.(m); waiting.delete(m.id); } }
  });
  const call = (method, params = {}, sessionId) => new Promise((done, fail) => {
    waiting.set(++calls, (m) => m.error ? fail(new Error(m.error.message)) : done(m.result));
    chrome.stdio[3].write(JSON.stringify({ id: calls, method, params, sessionId }) + "\0");
  });
  const open = async () => {
    const { targetId } = await call("Target.createTarget", { url: site, newWindow: true });
    const { sessionId } = await call("Target.attachToTarget", { targetId, flatten: true });
    const run = async (expression) => {
      const r = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true }, sessionId);
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
      return r.result.value;
    };
    for (let n = 0; ; n++) { if (await run("typeof window.join === 'function'").catch(() => false)) break; if (n > 200) throw new Error("the page did not load"); await sleep(50); }
    run.close = () => call("Target.closeTarget", { targetId });
    return run;
  };
  const close = async () => { chrome.kill("SIGKILL"); await sleep(300); rmSync(work, { recursive: true, force: true, maxRetries: 5 }); };
  return { open, close, chrome };
};

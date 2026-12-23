// Chrome over its debugging pipe, so that it may also run in another network
// namespace or on another machine.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
export const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const usual = { darwin: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", linux: "chrome" }[process.platform];

export const launch = async (site, before = [], more = []) => {
  const work = mkdtempSync(join(tmpdir(), "roost-"));
  const command = [...before, process.env.CHROME ?? usual, "--headless=new", "--remote-debugging-pipe", `--user-data-dir=${work}`, "--no-first-run", "--no-sandbox",
    `--unsafely-treat-insecure-origin-as-secure=${site}`, "--autoplay-policy=no-user-gesture-required", "--disable-background-timer-throttling",
    "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows", ...more, "about:blank"];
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
  const open = async (url = site) => {
    // Cookies of its own, as another person's browser.
    const { browserContextId } = await call("Target.createBrowserContext");
    const { targetId } = await call("Target.createTarget", { url, browserContextId, newWindow: true, width: 1200, height: 760 });
    const { sessionId } = await call("Target.attachToTarget", { targetId, flatten: true });
    const run = async (expression) => {
      const r = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true, userGesture: true }, sessionId);
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
      return r.result.value;
    };
    for (let n = 0; ; n++) { if (await run("document.readyState === 'complete' && location.protocol.startsWith('http')").catch(() => false)) break; if (n > 200) throw new Error("the page did not load"); await sleep(50); }
    run.picture = async (path) => { await call("Page.bringToFront", {}, sessionId); await sleep(200); writeFileSync(path, Buffer.from((await call("Page.captureScreenshot", { format: "png" }, sessionId)).data, "base64")); };
    run.size = (width, height) => call("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: true }, sessionId);
    run.close = () => call("Target.disposeBrowserContext", { browserContextId });
    return run;
  };
  const close = async () => { chrome.kill("SIGKILL"); await sleep(300); rmSync(work, { recursive: true, force: true, maxRetries: 5 }); };
  return { open, close, chrome };
};

// Firefox does not speak Chrome's protocol, so Playwright drives it. `npx
// playwright-core install firefox` gets the version that belongs to it.
export const launchFirefox = async (isAllowed = true) => {
  const { firefox } = await import("playwright-core");
  const browser = await firefox.launch({ firefoxUserPrefs: { "media.navigator.streams.fake": true, "media.navigator.permission.disabled": isAllowed, "permissions.default.camera": isAllowed ? 1 : 2, "permissions.default.microphone": isAllowed ? 1 : 2, "media.autoplay.default": 0, "media.peerconnection.ice.loopback": true, "media.peerconnection.ice.obfuscate_host_addresses": false } });
  const open = async (url) => {
    const context = await browser.newContext({ viewport: { width: 1200, height: 673 } }), page = await context.newPage();
    await page.goto(url);
    // A press of a real button would count as one. This lets the page play sound.
    const run = (expression) => page.evaluate(expression);
    run.picture = (path) => page.screenshot({ path }); run.size = (width, height) => page.setViewportSize({ width, height }); run.close = () => context.close();
    return run;
  };
  return { open, close: () => browser.close() };
};

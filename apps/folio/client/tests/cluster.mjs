// Three real servers, their links cut and mended and the servers killed while
// people type in Chrome. Needs what browser.mjs needs, and openssl. Run from the
// workspace root:
//   node apps/folio/client/tests/cluster.mjs [part of a scenario's name]
import assert from "node:assert/strict";
import { Cluster } from "./browser/cluster.mjs";
import { sleep, until } from "./browser/harness.mjs";
import { changeRole, share, writer } from "./browser/people.mjs";

const faces = (page) => page.run(`document.querySelector(".faces")?.textContent ?? ""`);
const everyone = (pages, check, what) => until(what, async () => (await Promise.all(pages.map(check))).every(Boolean), 45000);
const reads = (pages, text) => everyone(pages, async (page) => (await page.text()) === text, JSON.stringify(text))
  .catch(async (error) => { throw new Error(`${error.message}, but found ${JSON.stringify(await Promise.all(pages.map((page) => page.text())))}`); });

// What each server says of a document, asked with one person's session.
const accounts = async (world, page, id) => {
  const cookie = (await page.call("Network.getCookies", { urls: [page.base] })).cookies.map(({ name, value }) => `${name}=${value}`).join("; ");
  return Promise.all(world.nodes.map(async (node) => {
    const parts = await Promise.all(["versions", "sharing", "activity"].map((part) => fetch(`${node.base}/api/documents/${id}/${part}`, { headers: { cookie } })));
    for (const part of parts) assert.equal(part.status, 200);
    const [versions, sharing, activity] = await Promise.all(parts.map((part) => part.json()));
    const seen = Object.assign({}, ...versions.map((version) => version.seen));
    const text = await fetch(`${node.base}/api/documents/${id}/versions/view`, { method: "POST", headers: { cookie, "content-type": "application/json" }, body: JSON.stringify({ version: { seen }, base: { seen: versions[0].seen } }) }).then((reply) => reply.json());
    return { versions, sharing, activity, text };
  }));
};

const agree = (all) => { for (const each of all.slice(1)) assert.deepEqual(each, all[0]); };

// Ada, Lin and Bob in one document, each on a server of their own.
const three = async (world) => {
  const [a, b, c] = world.nodes;
  const ada = await writer(world);
  const lin = await world.signUp("lin", "Lin Clark", "/", { base: b.base });
  const bob = await world.signUp("bob", "Bob Ross", "/", { base: c.base });
  await world.settled();
  await share(ada, "lin", "editor");
  await share(ada, "bob", "editor");
  await world.settled();
  for (const page of [lin, bob]) {
    await page.go(ada.address);
    await page.ready();
  }
  await ada.select(0);
  await ada.type("Start. ");
  await reads([ada, lin, bob], "Start. ");
  return { ada, lin, bob, a, b, c, id: ada.address.split("/")[2] };
};

export const peopleOnDifferentServersWriteTogether = async (world) => {
  const { ada, lin, bob } = await three(world);
  await Promise.all([[ada, "Lin Clark"], [ada, "Bob Ross"], [lin, "Ada Lovelace"], [bob, "Ada Lovelace"]].map(([page, name]) => until(`${name} beside the title`, async () => (await faces(page)).includes(name))));
  await lin.select(7);
  await until("a caret from another server", () => ada.run(`[...document.querySelectorAll(".caret span")].some((each) => each.textContent === "Lin Clark")`));
  await bob.select(0);
  await Promise.all([lin.type("z".repeat(20)), bob.type("a".repeat(20))]);
  await reads([ada, lin, bob], "a".repeat(20) + "Start. " + "z".repeat(20));
  // Signing out counts everywhere. The page keeps its text and says why.
  const status = () => fetch(`${world.nodes[2].base}/api/documents`, { headers: { cookie } }).then((reply) => reply.status);
  const cookie = (await lin.call("Network.getCookies", { urls: [lin.base] })).cookies.map(({ name, value }) => `${name}=${value}`).join("; ");
  assert.equal(await status(), 200);
  await lin.run(`fetch("/api/logout", { method: "POST" }).then((reply) => reply.status)`);
  await until("the session to end elsewhere", async () => (await status()) === 401);
};

export const aSplitWithACrashHealsAndLateEditsAreGone = async (world) => {
  const { ada, lin, bob, a, b, c, id } = await three(world);
  await world.stop(c, "SIGKILL");
  world.separate(a, b);
  await until("bob to be offline", async () => (await bob.status()).startsWith("Offline"));
  await bob.select(0);
  await bob.type("[bob, offline]");
  await ada.select(0);
  await ada.type("[ada]");
  await lin.select(7);
  await lin.type("[lin, before]");
  await sleep(1500);
  assert.equal(await changeRole(ada, "lin", null), 200);
  await sleep(1500);
  // Her server has not heard, so she can go on.
  await lin.type("[lin, after]");
  assert.equal(await lin.text(), "Start. [lin, before][lin, after]");
  assert.equal(await ada.text(), "[ada]Start. ");
  await until("the servers to miss each other", async () => (await world.peers(a)).every((peer) => !peer.connected), 45000);
  await until("nobody else beside the title", async () => !(await faces(ada)).includes("Lin"));

  world.separate(a, b, false);
  await lin.sees("you no longer have access to this document. What you wrote after losing it was not kept");
  await world.launch(c);
  await world.settled();
  await bob.ready();
  await everyone([ada, bob], async (page) => { const text = await page.text(); return ["[ada]", "[bob, offline]", "Start. [lin, before]"].every((part) => text.includes(part)) && !text.includes("after"); }, "one text");
  assert.equal(await ada.text(), await bob.text());
  await world.settled();
  const all = await accounts(world, ada, id);
  agree(all);
  assert.ok(!JSON.stringify(all[0].sharing).includes('"lin"'));
  assert.ok(!JSON.stringify(all[0].text).includes("after"));
  world.problems.length = 0;
};

export const aPageTakesItsEditsToTheNextServer = async (world) => {
  const { ada, lin, bob, a, b, c, id } = await three(world);
  // Ada's server accepts this and is lost before anyone else hears of it.
  world.separate(a, b);
  world.separate(a, c);
  await ada.select(0);
  await ada.type("[only on the first server]");
  await until("the edit to be saved", async () => (await ada.status()) === "Connected");
  await world.stop(a, "SIGKILL");
  world.front.move(b.port);
  await reads([ada, lin, bob], "[only on the first server]Start. ");
  await lin.select(0);
  await lin.type("ok ");
  await reads([ada, lin, bob], "ok [only on the first server]Start. ");
  // The first server returns with its own copy of the same edits.
  world.separate(a, b, false);
  world.separate(a, c, false);
  await world.launch(a);
  await world.settled();
  agree(await accounts(world, ada, id));
  await reads([ada, lin, bob], "ok [only on the first server]Start. ");
  world.problems.length = 0;
};

export const linksAreForServersOnly = async (world) => {
  const [a, b] = world.nodes;
  const upgrade = { connection: "Upgrade", upgrade: "websocket", "sec-websocket-version": "13", "sec-websocket-key": "AAAAAAAAAAAAAAAAAAAAAA==" };
  const { request } = await import("node:http");
  const ask = (port, headers) => new Promise((done, fail) => {
    const asked = request({ port, host: "127.0.0.1", path: "/cluster", headers: { ...upgrade, ...headers } }, (reply) => { reply.resume(); done(reply.statusCode); });
    asked.on("upgrade", (reply, socket) => { socket.destroy(); done(reply.statusCode); });
    asked.on("error", fail);
    asked.end();
  });
  assert.notEqual(await ask(a.port, {}), 101, "users cannot reach the link");
  assert.equal(await ask(a.inner, { cookie: "session=x" }), 403);
  assert.equal(await ask(a.inner, { origin: a.base }), 403);
  const metrics = await fetch(`http://127.0.0.1:${a.inner}/metrics`).then((reply) => reply.text());
  assert.equal(metrics.match(/^folio_peer_connected\{.*\} 1$/gm).length, 2);
  assert.ok(metrics.includes("folio_peer_waiting_entries") && metrics.includes("folio_peer_last_heard_timestamp_seconds"));
  assert.equal((await fetch(`${a.base}/metrics`)).headers.get("content-type")?.includes("version=0.0.4") ?? false, false);
  assert.equal(await world.stop(b, "SIGTERM"), 0);
  // Losing a peer does not make a server unready.
  await until("the loss to show", async () => (await world.peers(a)).some((peer) => !peer.connected && peer.trouble));
  assert.ok((await fetch(`http://127.0.0.1:${a.inner}/readyz`)).ok);
};

let failed = 0;
const spoken = (name) => name.replace(/[A-Z]/g, (letter) => ` ${letter.toLowerCase()}`);
const scenarios = { peopleOnDifferentServersWriteTogether, aSplitWithACrashHealsAndLateEditsAreGone, aPageTakesItsEditsToTheNextServer, linksAreForServersOnly };
await Promise.all(Object.entries(scenarios).filter(([name]) => spoken(name).includes(process.argv[2] ?? "")).map(async ([name, scenario]) => {
  const world = new Cluster();
  try {
    await world.begin();
    await scenario(world);
    assert.deepEqual(world.problems, []);
    console.log(`ok      ${spoken(name)}`);
  } catch (error) {
    failed++;
    console.log(`FAILED  ${spoken(name)}\n${error.stack}\n${world.problems.join("\n")}`);
    for (const node of world.nodes) console.log(`--- server ${node.index}\n${node.log.split("\n").slice(-12).join("\n")}`);
  } finally {
    await world.end();
  }
}));
process.exit(failed ? 1 : 0);

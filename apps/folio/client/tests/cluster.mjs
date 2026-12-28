// Three real servers, their links cut and mended and the servers killed while
// people type in Chrome. Needs what browser.mjs needs, and openssl. Run from the
// workspace root:
//   node apps/folio/client/tests/cluster.mjs [part of a scenario's name]
import assert from "node:assert/strict";
import { Cluster } from "./browser/cluster.mjs";
import { showing, sleep, until } from "./browser/harness.mjs";
import { cell, give, looks, png } from "./browser/files.mjs";
import { changeRole, count, linkTo, share, writer } from "./browser/people.mjs";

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
const three = async (world, bobMay = "editor") => {
  const [a, b, c] = world.nodes;
  const ada = await writer(world);
  const lin = await world.signUp("lin", "Lin Clark", "/", { base: b.base });
  const bob = await world.signUp("bob", "Bob Ross", "/", { base: c.base });
  await world.settled();
  await share(ada, "lin", "editor");
  await share(ada, "bob", bobMay);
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

export const aServerThatKnowsNothingYetIsWaitedFor = async (world) => {
  const [a, b, c] = world.nodes;
  // The second and third hear nothing of what happens on the first.
  world.separate(a, b);
  world.separate(a, c);
  const ada = await writer(world);
  await ada.type("Here ");
  await give(ada, [png("a.png", 300, 200)]);
  const drawn = () => ada.run(`document.querySelector(".text img")?.naturalWidth === 300`);
  await until("the picture", drawn);
  world.front.move(b.port);
  await ada.sees("This server does not know this document or your sign-in yet");
  await ada.type("and there");
  assert.equal(await ada.text(), "Here and there");
  world.separate(a, b, false);
  await ada.ready();
  await until("the notice to go", async () => !(await ada.run("document.body.innerText")).includes("does not know this document"));
  await until("the edits to be saved", async () => (await ada.status()) === "Connected");
  await reads([ada], "Here and there");
  world.problems.length = 0;
};

export const aPictureOutlivesItsServer = async (world) => {
  const { ada, lin, a, b, c } = await three(world);
  world.separate(a, b);
  world.separate(a, c);
  await ada.select(0);
  await give(ada, [png("only.png", 320, 200, [20, 90, 160])]);
  await until("the picture", () => ada.run(`document.querySelector(".text img")?.naturalWidth === 320`));
  await world.stop(a, "SIGKILL");
  world.front.move(b.port);
  // Only this browser still has it. The page is loaded anew, so that it has to ask.
  await ada.ready();
  await ada.go(ada.address);
  await ada.ready();
  await until("the picture for everyone", () => lin.run(`document.querySelector(".text img")?.naturalWidth === 320`), 60000);
  world.separate(a, b, false);
  world.separate(a, c, false);
  await world.launch(a);
  await world.settled();
  world.problems.length = 0;
};

export const picturesTablesAndSuggestionsReachEveryServer = async (world) => {
  const { ada, lin, bob, id } = await three(world, "commenter");
  await ada.select(7);
  await ada.paste({ "text/html": "<table><tr><th>Tree</th><th>Size</th></tr><tr><td>Oak</td><td>20</td></tr></table>" });
  await ada.select(0);
  await give(ada, [png("a.png", 300, 200)]);
  const pages = [ada, lin, bob];
  // The file itself follows from server to server.
  await everyone(pages, (page) => page.run(`document.querySelector(".text img")?.naturalWidth === 300`), "the picture");
  for (const page of pages) await looks(page, "[300]Start. ;#Tree|#Size/Oak|20;");
  // Bob may only suggest: in a cell, and right after the picture.
  await bob.clickOn(cell(2, 1));
  await bob.press("End");
  await bob.type(" tree");
  // Pictures are not counted here, so this is between it and the words.
  await bob.select(0);
  await bob.type("Look! ");
  const proposed = (page) => page.run(`[...document.querySelectorAll(".sheet:not(.preview) .text ins")].map((each) => each.textContent).join("|")`);
  await everyone(pages, async (page) => (await proposed(page)) === "Look! | tree", "both suggestions");
  await lin.clickOn(".text .grid ins");
  await lin.sees("2 suggestions");
  assert.equal(await lin.run(`(() => { const card = [...document.querySelectorAll(".proposal")].find((each) => each.textContent.includes("tree")); const accept = [...card.querySelectorAll("button")].find((each) => each.textContent.trim() === "Accept"); accept?.click(); return !!accept; })()`), true);
  await everyone(pages, async (page) => (await proposed(page)) === "Look! ", "one accepted");
  for (const page of pages) await looks(page, "[300]Look! Start. ;#Tree|#Size/Oak tree|20;");
  // Names of versions belong to the document.
  await ada.click("Version history");
  await until("a version", () => ada.run(`!!document.querySelector(".revision")`));
  await ada.clickOn(".revision");
  await ada.click("Name this version");
  await ada.fill("#version-name", "With a table");
  await ada.press("Enter");
  await lin.click("Version history");
  await lin.sees("With a table");
  await world.settled();
  agree(await accounts(world, ada, id));
};

export const anInvitationIsUsedOnAnotherServer = async (world) => {
  const [a, b, c] = world.nodes;
  const ada = await writer(world, "ada", "Ada Lovelace", { base: a.base });
  await ada.type("Come in");
  await ada.click("Share");
  await until("the form", () => ada.run(`!!document.querySelector("#share-name")`));
  await ada.fill("#share-name", "sam@example.com");
  await ada.choose(".share-form select", "editor");
  await ada.click("Add");
  await ada.sees("An invitation is on its way to sam@example.com");
  const link = await linkTo(world, "sam@example.com", "invite", 1, "0.sqlite");
  await world.settled();
  const sam = await world.open(link, await world.person(), { base: b.base });
  await sam.sees("Ada Lovelace invites you");
  await sam.click("Continue");
  await until("the sign-in form", () => sam.run(`!!document.querySelector("#name")`));
  await sam.click("New here");
  await sam.fill("#name", "sam");
  await sam.fill("#display", "Sam Hill");
  await sam.fill("#password", "correct horse battery");
  await sam.click("Create account");
  await sam.click("Accept as Sam Hill");
  await sam.ready();
  await reads([ada, sam], "Come in");
  await sam.select(7);
  await sam.type("!");
  await reads([ada, sam], "Come in!");
  // Used on one server, it is used on all.
  await world.settled();
  const late = await world.open(link, await world.person(), { base: c.base });
  await late.sees("This invitation cannot be opened");
  world.problems.length = 0;
};

export const storedEditsReturnThroughAnotherServer = async (world) => {
  const [a, b, c] = world.nodes;
  const ada = await writer(world, "ada", "Ada Lovelace", { base: b.base });
  const lin = await world.signUp("lin", "Lin Clark");
  await world.settled();
  await share(ada, "lin", "editor");
  await world.settled();
  await lin.go(ada.address);
  await lin.ready();
  await ada.select(0);
  await ada.type("Start. ");
  await reads([ada, lin], "Start. ");
  // Lin loses access and gets it back, and her server hears of neither.
  world.separate(a, b);
  world.separate(a, c);
  assert.equal(await changeRole(ada, "lin", null), 200);
  await sleep(100);
  await lin.select(7);
  await lin.type("[without access]");
  await until("the edit to be saved", async () => (await lin.status()) === "Connected");
  await sleep(200);
  assert.equal(await changeRole(ada, "lin", "editor"), 200);
  // Then it dies, she goes on writing, and closes the page.
  await world.stop(a, "SIGKILL");
  await until("lin to be offline", async () => (await lin.status()).startsWith("Offline"));
  await lin.type("[offline]");
  await lin.sees("Your edits are kept in this browser");
  await lin.close();
  world.front.move(b.port);
  const back = await world.open(ada.address, lin.person);
  await back.ready();
  // Nobody there knows yet what the first server knows.
  await reads([ada, back], "Start. [without access][offline]");
  world.separate(a, b, false);
  world.separate(a, c, false);
  await world.launch(a);
  await reads([ada, back], "Start. [offline]");
  await world.settled();
  agree(await accounts(world, ada, ada.address.split("/")[2]));
  // With all of them on every server, the browser can forget them.
  await until("the browser to forget them", async () => (await count(back, "edits")) === 0, 60000);
  await back.select(7);
  await back.type("on ");
  await reads([ada, back], "Start. on [offline]");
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
const scenarios = { aServerThatKnowsNothingYetIsWaitedFor, aPictureOutlivesItsServer, peopleOnDifferentServersWriteTogether, aSplitWithACrashHealsAndLateEditsAreGone, aPageTakesItsEditsToTheNextServer, picturesTablesAndSuggestionsReachEveryServer, anInvitationIsUsedOnAnotherServer, storedEditsReturnThroughAnotherServer, linksAreForServersOnly };
await Promise.all(Object.entries(scenarios).filter(([name]) => spoken(name).includes(process.argv[2] ?? "")).map(async ([name, scenario]) => {
  const world = new Cluster();
  try {
    await world.begin();
    await scenario(world);
    assert.deepEqual(world.problems, []);
    console.log(`ok      ${spoken(name)}`);
  } catch (error) {
    failed++;
    console.log(`FAILED  ${spoken(name)}\n${error.stack}\n${world.problems.join("\n")}\n${await showing(world)}`);
    for (const node of world.nodes) console.log(`--- server ${node.index}\n${node.log.split("\n").slice(-12).join("\n")}`);
  } finally {
    await world.end();
  }
}));
process.exit(failed ? 1 : 0);

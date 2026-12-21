// Work survives closed pages, crashes and lost connections, and the browser
// forgets it when it should.
import assert from "node:assert/strict";
import { cpSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { sleep, until } from "./harness.mjs";
import { both, changeRole, pair, writer } from "./people.mjs";

const offline = (page) => until("offline", async () => (await page.status()).startsWith("Offline"));
const stop = async (world, ...pages) => { await world.halt("SIGKILL"); for (const page of pages) await offline(page); };
const start = async (world) => { await world.serve(); world.problems.length = 0; };
const becomes = (page, text) => until(JSON.stringify(text), async () => (await page.text()) === text, 30000)
  .catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await page.text())}`); });
// How many rows the browser holds in one of its tables.
const count = (page, table) => page.run(`new Promise((done) => { const open = indexedDB.open("folio"); open.onsuccess = () => { const all = open.result.transaction(${JSON.stringify(table)}).objectStore(${JSON.stringify(table)}).count(); all.onsuccess = () => { open.result.close(); done(all.result); }; }; })`);
const stored = (page) => page.sees("Your edits are kept in this browser");
const prepared = (page) => until("the browser to be ready to work offline", async () => (await count(page, "spares")) === 3 && (await count(page, "documents")) > 0
  && page.run(`navigator.serviceWorker.ready.then(() => true)`));

export const unsentEditsAreSentByTheNextPage = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("before");
  await both(ada, lin, "before");
  await until("nothing left to store", async () => (await count(ada, "edits")) === 0);
  await stop(world, ada, lin);
  await ada.select(6);
  await ada.type(" after");
  await stored(ada);
  assert.equal(await count(ada, "edits"), 6);
  await ada.close();
  await start(world);
  await until("Lin to be back", async () => (await lin.status()) === "Connected", 40000);
  const elsewhere = await world.open("/", ada.person);
  await elsewhere.sees("Untitled");
  await elsewhere.go(ada.address);
  await elsewhere.ready();
  await both(elsewhere, lin, "before after");
  await until("the browser to forget them", async () => (await count(elsewhere, "edits")) === 0);
  // The author is known to those who were there all along.
  await lin.click("Activity");
  await lin.sees("Ada Lovelace edited the text");
  assert.deepEqual(world.dialogs, []);
};

export const aCrashLosesNothing = async (world) => {
  const ada = await writer(world, "ada", "Ada Lovelace", { person: undefined });
  await ada.type("one");
  await prepared(ada);
  await stop(world, ada);
  await ada.type(" two");
  await stored(ada);
  await world.crash();
  await start(world);
  const again = await world.open(ada.address);
  // A browser writes cookies to disk when it likes, so the crash may have
  // signed her out. The edits wait until she is back.
  if (await until("some page", () => again.run(`document.querySelector("#password") ? "login" : document.querySelector(".status") ? "editor" : ""`)) === "login") {
    await again.fill("#name", "ada");
    await again.fill("#password", "correct horse battery");
    await again.click("Sign in");
  }
  await again.ready();
  await becomes(again, "one two");
};

export const documentsOpenWithoutAConnection = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("Read me anywhere");
  await ada.fill("#title", "Field notes");
  await ada.press("Enter");
  await prepared(ada);
  await sleep(700);
  await world.halt("SIGKILL");
  await ada.go(ada.address);
  await becomes(ada, "Read me anywhere");
  await until("the title", () => ada.run(`document.querySelector("#title").value === "Field notes"`));
  await ada.select(0);
  await ada.type("1 ");
  await stored(ada);
  // Tabs opened later build on that, each under a name of its own.
  const second = await world.open(ada.address, ada.person);
  await becomes(second, "1 Read me anywhere");
  await second.select(0);
  await second.type("2 ");
  await stored(second);
  await second.close();
  const third = await world.open(ada.address, ada.person);
  await becomes(third, "2 1 Read me anywhere");
  await third.select(0);
  await third.type("3 ");
  await stored(third);
  await ada.type("still 1 ");
  const list = await world.open("/", ada.person);
  await list.sees("These are kept in this browser");
  await list.sees("Field notes");
  // What is stored names each site once.
  const sites = await ada.run(`new Promise((done) => { const open = indexedDB.open("folio"); open.onsuccess = () => { const all = open.result.transaction("edits").objectStore("edits").getAll(); all.onsuccess = () => done(all.result.map((row) => row.site)); }; })`);
  assert.equal(new Set(sites).size, 3);
  await start(world);
  for (const page of [ada, third, lin]) await until("reconnection", async () => (await page.status()) === "Connected", 40000);
  await becomes(lin, "3 2 1 still 1 Read me anywhere");
  await both(ada, third, "3 2 1 still 1 Read me anywhere");
  await until("nothing left to store", async () => (await count(ada, "edits")) === 0);
  world.problems.length = 0;
};

export const leavingWarnsOnlyWhenWorkWouldBeLost = async (world) => {
  const ada = await writer(world);
  await ada.type("saved at once");
  await sleep(100);
  await ada.go("/login");
  assert.deepEqual(world.dialogs, []);
  await ada.go(ada.address);
  await ada.ready();
  await ada.select(0);
  await stop(world, ada);
  await ada.type("kept here ");
  await stored(ada);
  await ada.go("/login");
  assert.deepEqual(world.dialogs, []);
  await start(world);
  // The same without anywhere to keep it.
  const bare = await world.open("/", ada.person, { before: `IDBFactory.prototype.open = () => { throw new Error("no storage here"); }` });
  await bare.go(ada.address);
  await bare.ready();
  await bare.select(0);
  await bare.type("x");
  await until("the letter to be saved", async () => (await bare.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/versions").then((reply) => reply.json())`)).length > 0);
  await sleep(200);
  await bare.go("/");
  assert.deepEqual(world.dialogs, []);
  await bare.go(ada.address);
  await bare.ready();
  await bare.select(0);
  await stop(world, bare);
  await bare.type("lost? ");
  await bare.sees("Keep this page open");
  await start(world);
  // Sent, so there is nothing to warn about, until the server is gone again.
  await until("reconnection", async () => (await bare.status()) === "Connected", 40000);
  await stop(world, bare);
  await bare.type("lost!");
  await world.serve();
  await bare.call("Page.navigate", { url: `${world.base}/login` });
  await until("a warning", () => world.dialogs.length === 1);
  assert.deepEqual(world.dialogs, ["beforeunload"]);
  world.problems.length = 0;
};

export const lostAccessLeavesTheTextToCopy = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("Shared. ");
  await both(ada, lin, "Shared. ");
  await stop(world, ada, lin);
  await lin.select(8);
  await lin.type("Lin's hard work");
  await stored(lin);
  await lin.close();
  await start(world);
  await until("Ada to be back", async () => (await ada.status()) === "Connected", 40000);
  assert.equal(await changeRole(ada, "lin", "viewer"), 200);
  const back = await world.open(ada.address, lin.person);
  await back.sees("Some of your edits could not be saved");
  assert.equal(await back.run(`document.querySelector(".leftover textarea").value`), "Shared. Lin's hard work");
  await becomes(back, "Shared. ");
  await changeRole(ada, "lin", null);
  await back.go(ada.address);
  await back.sees("This document is not available");
  await back.sees("Some of your edits could not be saved");
  await back.sees("you no longer have access to this document");
  assert.equal(await back.run(`document.querySelector(".leftover textarea").value`), "Shared. Lin's hard work");
  await back.click("Discard");
  await until("the browser to forget it", async () => (await count(back, "edits")) + (await count(back, "copies")) === 0);
  assert.equal(await ada.text(), "Shared. ");
  world.problems.length = 0;
};

export const signingOutForgetsWhatIsKept = async (world) => {
  const ada = await writer(world);
  await ada.type("private");
  await prepared(ada);
  const other = await world.open("/", ada.person);
  await other.sees("Untitled");
  await stop(world, ada);
  await ada.type(" thoughts");
  await stored(ada);
  await ada.close();
  await start(world);
  await other.click("Sign out");
  await other.sees("This browser holds edits that were never sent");
  await other.click("Stay signed in");
  assert.equal(await count(other, "edits"), 9);
  const watching = await world.open(ada.address, ada.person);
  await watching.ready();
  await becomes(watching, "private thoughts");
  await until("nothing left to store", async () => (await count(other, "edits")) === 0);
  await other.click("Sign out");
  // Every tab of that person stops.
  for (const page of [other, watching]) await until("the sign-in page", () => page.run(`location.pathname === "/login"`));
  for (const table of ["edits", "copies", "documents", "spares", "about"]) assert.equal(await count(other, table), 0, table);
  // Whoever comes next sees none of it, connected or not.
  await other.click("New here");
  await other.fill("#name", "eve");
  await other.fill("#password", "correct horse battery");
  await other.click("Create account");
  await other.sees("Nothing here yet");
  await world.halt("SIGKILL");
  await other.go(ada.address);
  await other.sees("Cannot reach the server");
  assert.equal(await other.text(), "");
  world.problems.length = 0;
};

export const aNewAppTakesOver = async (world) => {
  const ada = await writer(world);
  await prepared(ada);
  const cached = () => ada.run(`caches.keys().then((names) => Promise.all(names.map(async (name) => (await (await caches.open(name)).keys()).map((request) => new URL(request.url).pathname)))).then((all) => all.map((each) => each.sort().join(" ")))`);
  const files = "/ /assets/elm.js /assets/folio.css /assets/folio.js";
  assert.deepEqual(await cached(), [files]);
  const names = await ada.run(`caches.keys()`);
  // The same server with one file changed.
  await world.halt("SIGKILL");
  world.assets = join(world.work, "assets");
  cpSync("apps/folio/client/public", world.assets, { recursive: true });
  writeFileSync(join(world.assets, "folio.css"), readFileSync(join(world.assets, "folio.css"), "utf8") + "\n:root { --release: two; }\n");
  await start(world);
  const release = () => ada.run(`getComputedStyle(document.documentElement).getPropertyValue("--release").trim()`);
  await ada.go(ada.address);
  assert.equal(await release(), "two");
  await until("the old files to go", async () => { const now = await ada.run(`caches.keys()`); return now.length === 1 && now[0] !== names[0]; });
  assert.deepEqual(await cached(), [files]);
  await world.halt("SIGKILL");
  await ada.go(ada.address);
  assert.equal(await release(), "two");
  world.problems.length = 0;
};

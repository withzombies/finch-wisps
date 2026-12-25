// What a page starts from: its own copy, or the history over HTTP.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { both, changeRole, count, pair, share, writer } from "./people.mjs";

// Notes what the server sends, and what the page showed before it did.
const watch = `
  globalThis.sent = { fetched: 0, before: "", operations: [] };
  const [Socket, get] = [WebSocket, fetch];
  globalThis.fetch = (path, options) => { if (String(path).endsWith("/edits")) sent.fetched++; return get(path, options); };
  globalThis.WebSocket = class extends Socket {
    constructor(...all) {
      super(...all);
      this.addEventListener("message", ({ data }) => {
        const message = JSON.parse(data);
        if (sent.welcome) return;
        sent.before += document.querySelector(".text")?.textContent ?? "";
        if (message.case === "edit") sent.operations.push(...message.data.operations);
        if (message.case === "welcome") { sent.operations.push(...message.data._0.operations); sent.welcome = true; }
      });
    }
  };`;
const enter = async (world, path, person) => {
  const page = await world.open(path, person, { before: watch });
  await page.ready();
  return page;
};
const sent = (page) => page.run("sent");
const kept = (page) => until("a copy in the browser", async () => (await count(page, "documents")) > 0 && (await count(page, "edits")) === 0);

export const aPageThatReturnsGetsOnlyWhatIsNew = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("before");
  await both(ada, lin, "before");
  await kept(ada);
  await sleep(700);
  await ada.close();
  await lin.select(6);
  await lin.type(" and after");
  await until("Lin's edits to be saved", async () => (await count(lin, "edits")) === 0);
  const again = await enter(world, ada.address, ada.person);
  await both(again, lin, "before and after");
  const { fetched, before, operations } = await sent(again);
  assert.equal(fetched, 0);
  assert.equal(before, "", "nothing shows before the server agrees");
  assert.equal(operations.length, " and after".length);
  // What came now is part of the copy next time.
  await again.select(0);
  await again.type("x");
  await both(again, lin, "xbefore and after");
  await kept(again);
  await sleep(700);
  await again.close();
  const third = await enter(world, ada.address, ada.person);
  await both(third, lin, "xbefore and after");
  assert.deepEqual((await sent(third)).operations, []);
};

export const aNewPageFetchesTheHistory = async (world) => {
  const ada = await writer(world);
  await ada.type("all of this");
  const lin = await world.signUp("lin", "Lin Clark");
  await share(ada, "lin", "editor");
  const page = await enter(world, ada.address, lin.person);
  await both(ada, page, "all of this");
  const { fetched, operations } = await sent(page);
  assert.equal(fetched, 1);
  assert.deepEqual(operations, []);
  await page.select(0);
  await page.type("and ");
  await both(ada, page, "and all of this");
  await kept(page);
};

export const whoeverLostAccessSeesNothingOfTheirCopy = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("secret");
  await both(ada, lin, "secret");
  await kept(lin);
  await sleep(700);
  await lin.close();
  assert.equal(await changeRole(ada, "lin", null), 200);
  const page = await world.open(ada.address, lin.person, { before: `globalThis.seen = ""; setInterval(() => { seen += document.querySelector(".text")?.textContent ?? ""; }, 1);` });
  await until("the copy to be gone", async () => (await count(page, "documents")) === 0 && (await count(page, "copies")) === 0);
  assert.equal(await page.run("seen"), "");
};

export const aCopyThatCannotBeReadIsReplaced = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("whole");
  await both(ada, lin, "whole");
  await kept(ada);
  await sleep(700);
  await ada.run(`new Promise((done) => { indexedDB.open("folio").onsuccess = ({ target }) => {
    const change = target.result.transaction("copies", "readwrite");
    change.objectStore("copies").openCursor().onsuccess = ({ target: { result } }) => { if (!result) return; const row = result.value; row.operations.forEach((operation) => { operation.change = null; }); result.update(row); result.continue(); };
    change.oncomplete = () => { target.result.close(); done(); };
  }; })`);
  await ada.close();
  const again = await enter(world, ada.address, ada.person);
  await both(again, lin, "whole");
  await sleep(700);
  await again.close();
  const third = await enter(world, ada.address, ada.person);
  await both(third, lin, "whole");
  assert.deepEqual((await sent(third)).operations, []);
};

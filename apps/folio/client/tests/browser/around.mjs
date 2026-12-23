// Everything around the text: signing in, the list, titles and sharing.
import assert from "node:assert/strict";
import { until } from "./harness.mjs";
import { pair, writer } from "./people.mjs";

const at = (page, path) => until(path, async () => (await page.run("location.pathname + location.search")) === path)
  .catch(async (error) => { throw new Error(`${error.message}, at ${await page.run("location.href")}`); });

export const signingInLeadsBack = async (world) => {
  const ada = await writer(world);
  const profile = await world.person();
  const lin = await world.open(ada.address, profile);
  await at(lin, `/login?next=${encodeURIComponent(ada.address)}`);
  await lin.click("New here");
  // Every mistake at once, each with its field.
  await lin.fill("#name", "lin clark");
  await lin.fill("#password", "short");
  await lin.click("Create account");
  await lin.sees("Password must have at least 10 characters.");
  await lin.sees("Name must be 2 to 32 lower-case letters");
  assert.deepEqual(await lin.run(`[...document.querySelectorAll("[aria-invalid=true]")].map((each) => each.id)`), ["name", "password"]);
  await lin.fill("#name", "lin");
  await lin.fill("#password", "correct horse battery");
  await lin.click("Create account");
  await at(lin, ada.address);
  await lin.sees("This document is not available");
  await lin.click("Go to your documents");
  await lin.click("Sign out");
  await at(lin, "/login");
  for (const next of ["https://evil.test/", "//evil.test/d/x", "/\\evil.test", "javascript:alert(1)", "/d/../../evil"]) {
    await lin.go(`/login?next=${encodeURIComponent(next)}`);
    await lin.fill("#name", "Lin");
    await lin.fill("#password", "correct horse battery");
    await lin.click("Sign in");
    await at(lin, "/");
    await lin.sees("Nothing here yet");
  }
  world.problems.length = 0;
};

export const titlesAndTheList = async (world) => {
  const { ada, lin } = await pair(world, "viewer");
  await ada.fill("#title", "Plans for spring");
  await ada.press("Enter");
  await until("the new title", () => lin.run(`document.querySelector("h1.title").textContent === "Plans for spring" && document.title.startsWith("Plans for spring")`));
  await lin.click("Your documents");
  await lin.sees("Plans for spring");
  await lin.sees("From Ada Lovelace, you can view");
  await lin.click("Plans for spring");
  await lin.ready();
  await ada.click("Activity");
  await ada.sees("renamed it to “Plans for spring”");
  await ada.sees("shared it with Lin Clark");
};

export const sharingByLink = async (world) => {
  const ada = await writer(world);
  await ada.type("open to all");
  const lin = await world.signUp("lin", "Lin Clark", ada.address);
  await lin.sees("This document is not available");
  await ada.click("Share");
  await until("the dialog", () => ada.run(`!!document.querySelector("dialog[open] .members")`));
  await ada.fill("#share-name", "nobody");
  await ada.click("Add");
  await ada.sees("Nobody here is called “nobody”");
  await ada.choose("[aria-labelledby=link-title]", "commenter");
  await until("the link to open", () => ada.run(`document.querySelector("[aria-labelledby=link-title]").value === "commenter"`));
  await until("Lin to get in", async () => { await lin.go(ada.address); await lin.ready(); return true; });
  assert.equal(await lin.text(), "open to all");
  assert.deepEqual(await lin.run(`[...document.querySelectorAll("#mode option")].map((each) => each.value)`), ["Suggesting", "Preview: all accepted", "Preview: none accepted"]);
  // Escape closes a dialog, and the focus goes back to its button.
  await ada.press("Escape");
  await until("focus on the button", () => ada.run(`!document.querySelector("dialog") && document.activeElement.id === "share-button"`));
  world.problems.length = 0;
};

export const theToolbarByKeyboard = async (world) => {
  const ada = await writer(world);
  await ada.type("word");
  await ada.select(0, 4);
  await ada.run(`document.querySelector("#tool-bold").focus()`);
  await ada.press("ArrowRight");
  await until("italic to have the focus", () => ada.run(`document.activeElement.id === "tool-italic"`));
  assert.equal(await ada.run(`document.querySelectorAll(".toolbar [tabindex='0']").length`), 1);
  await ada.run(`document.activeElement.click()`);
  await until("italic", async () => (await ada.html()).includes("<em>word</em>"));
  assert.equal(await ada.run(`document.activeElement.id`), "tool-italic");
};

// More than one socket message may hold (8 MiB), so it must arrive in parts.
export const openingAHugeHistory = async (world) => {
  const ada = await writer(world);
  await ada.type("Still here");
  const result = await ada.run(`new Promise((done) => {
    const socket = new WebSocket(location.href.replace("http", "ws") + "/socket");
    let sent = false;
    socket.onopen = () => socket.send(JSON.stringify({ case: "hello", data: { identity: null, version: { seen: {} }, void: [] } }));
    socket.onclose = () => done("closed");
    socket.onmessage = ({ data }) => {
      const message = JSON.parse(data);
      if (message.case === "refused") done(message.data.reason);
      if (message.case !== "welcome" || sent) return;
      sent = true;
      const { identity: { site }, operations } = message.data._0;
      const clock = Math.max(...operations.map(({ change }) => change.data.id.counter + (change.data.text ?? "x").length - 1));
      for (let n = 1; n <= 640; n++) {
        const change = { case: "put", data: { id: { counter: clock + n, site }, key: "comment/t/" + site + "/1", value: "x".repeat(16000) } };
        socket.send(JSON.stringify({ case: "edit", data: { operations: [{ site, seq: n, change }] } }));
      }
      // One question at a time, so none is left when the page goes away.
      const ask = async () => {
        const events = await (await fetch("/api/documents/" + location.pathname.split("/")[2] + "/activity")).json();
        if (events.filter((event) => event.kind === "commented").length === 640) done("saved"); else setTimeout(ask, 500);
      };
      ask();
    };
  })`);
  assert.equal(result, "saved");
  await ada.go(ada.address);
  await ada.ready();
  assert.equal(await ada.text(), "Still here");
};

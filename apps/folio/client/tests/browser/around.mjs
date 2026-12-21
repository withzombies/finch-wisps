// Everything around the text: signing in, the list, titles and sharing.
import assert from "node:assert/strict";
import { until } from "./harness.mjs";
import { pair, share, writer } from "./people.mjs";

const at = (page, path) => until(path, async () => (await page.run("location.pathname + location.search")) === path)
  .catch(async (error) => { throw new Error(`${error.message}, at ${await page.run("location.href")}`); });

export const signingInLeadsBack = async (world) => {
  const ada = await writer(world);
  const profile = await world.person();
  const lin = await world.open(ada.address, profile);
  await at(lin, `/login?next=${encodeURIComponent(ada.address)}`);
  await lin.click("New here");
  await lin.fill("#name", "lin");
  await lin.fill("#password", "short");
  await lin.click("Create account");
  await lin.sees("At least 10 characters");
  await lin.fill("#password", "correct horse battery");
  await share(ada, "lin", "editor").catch(() => {});
  await lin.click("Create account");
  await at(lin, ada.address);
  await lin.sees("This document is not available");
  await ada.click("Close").catch(() => {});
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
  await lin.sees("You can read and comment");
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

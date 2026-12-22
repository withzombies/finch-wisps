// Several people in one document: merging, access, comments and history.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { both, changeRole, pair, same } from "./people.mjs";

export const editsMergeAndCaretsStay = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("Hello world 🐦");
  await both(ada, lin, "Hello world 🐦");
  await lin.select(5);
  await ada.select(0);
  await ada.type("Oh. ");
  await both(ada, lin, "Oh. Hello world 🐦");
  assert.equal(await lin.caret(), 9);
  await ada.select(0);
  await lin.select([...(await lin.text())].length);
  await Promise.all([ada.type("a".repeat(40)), lin.type("z".repeat(40))]);
  await both(ada, lin, "a".repeat(40) + "Oh. Hello world 🐦" + "z".repeat(40));
  // Each sees the other by name.
  await until("a named caret", () => ada.run(`document.querySelector(".caret span")?.textContent === "Lin Clark"`));
  assert.ok(await ada.run(`document.querySelector(".faces").textContent.includes("Lin Clark")`));
};

export const undoReversesOnlyYourOwnWork = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("one two three");
  await both(ada, lin, "one two three");
  await sleep(1100);
  await ada.selectWords("two");
  await ada.press("Mod+B");
  await until("bold", async () => (await lin.html()).includes("<strong>two</strong>"));
  await ada.type("2");
  await both(ada, lin, "one 2 three");
  await lin.select(5);
  await lin.type("!");
  await lin.select(0);
  await lin.type("Lin: ");
  await both(ada, lin, "Lin: one 2! three");
  await ada.press("Mod+Z");
  await both(ada, lin, "Lin: one !two three");
  await until("two is bold again", async () => (await lin.html()).includes("<strong>two</strong>"));
  await ada.press("Mod+Z");
  await until("no bold", async () => !(await lin.html()).includes("<strong>"));
  await ada.press("Mod+Z");
  await both(ada, lin, "Lin: !");
  for (let i = 0; i < 3; i++) await ada.press("Mod+Shift+Z");
  await both(ada, lin, "Lin: one 2! three");
  await lin.press("Mod+Z");
  await both(ada, lin, "one 2! three");
};

export const offlineWorkMerges = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("middle");
  await both(ada, lin, "middle");
  await world.halt("SIGKILL");
  for (const page of [ada, lin]) await until("offline", async () => (await page.status()).startsWith("Offline"));
  await ada.select(0);
  await ada.type("[A]");
  await ada.press("Mod+Alt+2");
  await lin.select(6);
  await lin.type("[L]");
  world.problems.length = 0;
  await world.serve();
  for (const page of [ada, lin]) await until("reconnection", async () => (await page.status()) === "Connected", 40000);
  await both(ada, lin, "[A]middle[L]");
  assert.ok((await lin.html()).startsWith("<h2"));
  world.problems.length = 0;
  assert.equal(await world.halt("SIGTERM"), 0);
};

export const accessChangesApplyAtOnce = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("shared words");
  await both(ada, lin, "shared words");
  assert.equal(await changeRole(ada, "lin", "commenter"), 200);
  await lin.sees("You can now comment and suggest changes");
  // From now on what they type is a suggestion.
  await lin.select(0);
  await lin.type("x");
  await until("a suggestion", () => ada.run(`document.querySelector("ins")?.textContent === "x"`));
  await lin.press("Backspace");
  await both(ada, lin, "shared words");
  await lin.selectWords("shared");
  await lin.click("Comment");
  await lin.fill("#new-comment", "From a commenter");
  await lin.press("Mod+Enter");
  await until("an anchor", () => ada.run(`document.querySelector(".anchor.open")?.textContent === "shared"`));
  await changeRole(ada, "lin", "viewer");
  await lin.sees("You can now only read");
  assert.equal(await lin.run(`document.querySelector(".text").contentEditable`), "false");
  assert.ok(!(await lin.run(`!!document.querySelector(".toolbar, .comment-button")`)));
  await changeRole(ada, "lin", "editor");
  await lin.sees("You can now edit");
  await lin.select(0);
  await lin.type("I ");
  await both(ada, lin, "I shared words");
  await changeRole(ada, "lin", null);
  await lin.sees("Editing stopped: you no longer have access");
  await lin.type("x");
  assert.equal(await lin.text(), "I shared words");
  await ada.type("more");
  await sleep(300);
  assert.equal(await lin.text(), "I shared words");
  await lin.go(ada.address);
  await lin.sees("This document is not available");
  world.problems.length = 0;
};

export const comments = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("A line worth discussing");
  await both(ada, lin, "A line worth discussing");
  await lin.selectWords("worth");
  await lin.press("Mod+Alt+M");
  await lin.fill("#new-comment", "Is it? <img src=x onerror=alert(1)>");
  await lin.clickOn(".thread .primary");
  await until("the anchor", () => ada.run(`document.querySelector(".anchor.open")?.textContent === "worth"`));
  await ada.clickOn(".anchor.open");
  await ada.sees("Is it? <img src=x onerror=alert(1)>");
  assert.equal(await ada.run(`document.querySelectorAll(".side img").length`), 0);
  assert.ok(!(await ada.run(`[...document.querySelectorAll(".own button")].length`)), "only the author may edit");
  await ada.fill(".thread footer textarea", "It is.");
  await ada.press("Mod+Enter");
  await lin.sees("It is.");
  await lin.click("Edit");
  await lin.fill(".messages textarea", "Is it really?");
  await lin.click("Save");
  await ada.sees("Is it really?");
  await ada.sees("edited");
  await ada.click("Resolve");
  await until("no open anchor", () => lin.run(`!document.querySelector(".anchor.open")`));
  await lin.click("1 resolved");
  await lin.click("Reopen");
  await until("the anchor again", () => ada.run(`!!document.querySelector(".anchor.open")`));
  // Lin's thread moves out of the resolved list, and its buttons with it.
  await until("the thread to reopen", () => lin.run(`!!document.querySelector(".anchor.open") && ![...document.querySelectorAll("button")].some((each) => each.textContent === "Reopen")`));
  await lin.click("Delete");
  await until("one message", () => ada.run(`document.querySelectorAll(".messages li").length === 1`));
  await ada.selectWords("worth ");
  await ada.type("w");
  await ada.sees("The text was deleted");
  await same(ada, lin);
};

export const restoringARevision = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("First draft\nkeep this line");
  await ada.select(0);
  await ada.press("Mod+Alt+1");
  await both(ada, lin, "First draft\nkeep this line");
  await lin.selectWords("keep");
  await lin.click("Comment");
  await lin.fill("#new-comment", "note");
  await lin.press("Mod+Enter");
  await until("the anchor", () => ada.run(`!!document.querySelector(".anchor.open")`));
  await ada.fill("#title", "First title");
  await ada.press("Enter");
  // Steps end at a pause or where someone else takes over.
  await sleep(700);
  await lin.select(0, 5);
  await lin.type("Ruined");
  await lin.fill("#title", "Second title");
  await lin.press("Enter");
  await both(ada, lin, "Ruined draft\nkeep this line");
  await until("the new title", () => ada.run(`document.querySelector("#title").value === "Second title"`));
  await ada.click("Version history");
  await until("a version", () => ada.run(`!!document.querySelector(".revision")`));
  await ada.click("Steps of");
  await until("two steps", () => ada.run(`document.querySelectorAll(".steps .revision").length === 2`));
  // The newest first: what Lin did, and what was there before.
  await ada.clickOn(".steps .revision");
  await ada.sees("Lin Clark added 6 characters, removed 5 characters");
  await ada.sees("Renamed from “First title” to “Second title”");
  assert.equal(await ada.run(`document.querySelector(".preview del").textContent + document.querySelector(".preview ins").textContent`), "FirstRuined");
  // What changed stays within its line.
  assert.deepEqual(await ada.run(`[...document.querySelectorAll(".preview .text :is(ins, del)")].map((each) => getComputedStyle(each).display)`), ["inline", "inline"]);
  await ada.clickOn(".tick input");
  await until("the version alone", () => ada.run(`!document.querySelector(".preview del") && document.querySelector(".preview .text h1").textContent === "Ruined draft"`));
  await ada.clickOn(".tick input");
  await ada.clickOn(".steps li:last-child .revision");
  await until("the preview", () => ada.run(`document.querySelector(".preview .text h1")?.textContent === "First draft"`));
  assert.equal(await lin.text(), "Ruined draft\nkeep this line");
  await ada.click("Name this version");
  await ada.fill("#version-name", "Before <b>Lin</b>");
  await ada.press("Enter");
  await until("the name", () => ada.run(`document.querySelector(".named .who")?.textContent === "Before <b>Lin</b>"`));
  await lin.click("Version history");
  await lin.sees("Before <b>Lin</b>");
  await lin.clickOn(".named .revision");
  await until("the preview", () => lin.run(`document.querySelector(".preview .text h1")?.textContent === "First draft"`));
  await lin.click("Back");
  await ada.click("Restore this version");
  await both(ada, lin, "First draft\nkeep this line");
  await until("the old title", () => lin.run(`document.querySelector("#title").value === "First title"`));
  assert.equal(await lin.run(`document.querySelector(".anchor.open").textContent`), "keep");
  await ada.click("Undo");
  await both(ada, lin, "Ruined draft\nkeep this line");
};

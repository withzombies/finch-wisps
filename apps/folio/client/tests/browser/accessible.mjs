// Every page and panel is checked with axe-core, in both colour schemes, and
// Chrome's own accessibility tree is read the way a screen reader would.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { sleep, until } from "./harness.mjs";
import { cell, give, png } from "./files.mjs";
import { pair } from "./people.mjs";

const audit = async (page, where) => {
  // Colours fade in, and a colour half way is not what anyone reads. The first pictures
  // begin the fading, however slow the machine is.
  await sleep(50);
  await page.run(`new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))).then(() => Promise.allSettled(document.getAnimations().map((each) => each.finished))).then(() => true)`);
  // In a block, because WebDriver would take it for one expression.
  await page.run(`{ ${readFileSync(createRequire(import.meta.url).resolve("axe-core/axe.min.js"), "utf8")}; undefined }`);
  const found = await page.run(`axe.run(document, { resultTypes: ["violations"], runOnly: ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa", "best-practice"] }).then(({ violations }) => violations.map(({ id, help, nodes }) => id + ": " + help + "\\n    " + nodes.slice(0, 5).map((node) => node.html.slice(0, 160) + " " + (node.any[0]?.message ?? node.all[0]?.message ?? "")).join("\\n    ")))`);
  assert.deepEqual(found, [], `${where}\n${found.join("\n")}`);
};

const everywhere = async (world, dark) => {
  const stranger = await world.open("/login", await world.person(), { dark });
  await audit(stranger, "signing in");
  await stranger.click("New here");
  await audit(stranger, "signing up");
  for (const path of ["/forgot", "/reset#x", "/confirm#x", "/invite#x"]) {
    await stranger.go(path);
    await until("a heading", () => stranger.run(`!!document.querySelector("h1")`));
    await audit(stranger, path);
  }
  const { ada, lin } = await pair(world);
  await ada.look({ dark });
  await ada.type("A heading\nSome words to discuss\nitem");
  await ada.press("Mod+Shift+8");
  await ada.select(0);
  await ada.press("Mod+Alt+1");
  await ada.selectWords("words");
  await ada.press("Mod+K");
  await ada.fill("#link-address", "example.com");
  await audit(ada, "a link");
  await ada.press("Enter");
  await ada.selectWords("discuss");
  await ada.click("Text colour");
  await until("the menu", () => ada.run(`!!document.querySelector("#swatch-color-none")`));
  await audit(ada, "the colours");
  for (const colour of ["Red", "Orange", "Green", "Blue", "Purple", "Grey"]) {
    await ada.click(colour);
    await until("the menu to close", () => ada.run(`!document.querySelector(".popover:not([popover])")`));
    await audit(ada, `${colour} text`);
    await ada.click("Text colour");
    await until("the menu", () => ada.run(`!!document.querySelector("#swatch-color-none")`));
  }
  await ada.press("Escape");
  await lin.selectWords("Some");
  await lin.click("Comment");
  await lin.fill("#new-comment", "Which?");
  await lin.press("Mod+Enter");
  await ada.click("Comments");
  await ada.sees("Which?");
  await audit(ada, "comments");
  await ada.click("Activity");
  await ada.sees("commented");
  await audit(ada, "activity");
  await ada.click("Version history");
  await until("a version", () => ada.run(`!!document.querySelector(".revision")`));
  await ada.click("Steps of");
  await until("steps", () => ada.run(`!!document.querySelector(".steps .revision")`));
  await ada.clickOn(".revision");
  await until("the changes", () => ada.run(`!!document.querySelector(".preview ins")`));
  await audit(ada, "an old version");
  await ada.click("Name this version");
  await until("the field", () => ada.run(`!!document.querySelector("#version-name")`));
  await audit(ada, "naming a version");
  await ada.click("Cancel");
  await ada.click("Back");
  // A suggestion, and one in a table beside a picture.
  await ada.choose("#mode", "Suggesting");
  await ada.selectWords("Some");
  await ada.type("Many");
  await ada.click("Comments");
  await ada.sees("Many");
  await audit(ada, "a suggestion");
  await ada.choose("#mode", "Preview: all accepted");
  await audit(ada, "a preview");
  await ada.click("Back");
  await ada.choose("#mode", "Editing");
  await ada.select(0);
  await ada.paste({ "text/html": "<table><tr><th>a</th><th>b</th></tr><tr><td>c</td><td>d</td></tr></table>" });
  await give(ada, [png("a.png", 20, 10)]);
  await until("the picture", () => ada.run(`!!document.querySelector(".text img")`));
  await audit(ada, "a table and a picture");
  await ada.clickOn(cell(1, 1));
  await ada.openTableMenu();
  await audit(ada, "the table menu");
  await ada.press("Escape");
  await ada.click("Share");
  await until("the dialog", () => ada.run(`!!document.querySelector("dialog[open] .members")`));
  await audit(ada, "sharing");
  await ada.click("Close");
  await lin.look({ width: 390, height: 800, dark });
  await audit(lin, "a phone");
  await lin.go("/");
  await lin.sees("From Ada Lovelace");
  await audit(lin, "the list");
  await lin.go("/account");
  await until("the account", () => lin.run(`document.querySelectorAll("form").length > 1`));
  await audit(lin, "the account");
  await audit(await world.open("/d/unknown", lin.person, { dark }), "a missing document");
  world.problems.length = 0;
};

export const pagesPassAnAccessibilityAudit = (world) => everywhere(world, false);
export const pagesPassAnAccessibilityAuditInTheDark = (world) => everywhere(world, true);

export const aScreenReaderFindsItsWay = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("Heading\nitem");
  await ada.press("Mod+Shift+8");
  await ada.type("\nsecond");
  await ada.press("Tab");
  await ada.select(0);
  await ada.press("Mod+Alt+1");
  await until("the heading", async () => (await lin.html()).includes("<h1"));
  await ada.call("Accessibility.enable");
  const { nodes } = await ada.call("Accessibility.getFullAXTree");
  const seen = nodes.filter((node) => !node.ignored).map(({ role, name, properties = [] }) => ({ role: role.value, name: name?.value ?? "", ...Object.fromEntries(properties.map((each) => [each.name, each.value.value])) }));
  const all = (role) => seen.filter((node) => node.role === role);
  for (const role of ["button", "textbox", "combobox", "link", "checkbox"]) {
    for (const node of all(role)) assert.ok(node.name.trim(), `a ${role} has no name: ${JSON.stringify(node)}`);
  }
  assert.deepEqual(all("textbox").map(({ name, multiline }) => [name, multiline]), [["Title", false], ["Document text", true]]);
  assert.equal(all("main").length, 1);
  assert.ok(all("heading").some(({ name, level }) => name === "Heading" && level === 1));
  assert.equal(all("list").filter(({ name }) => !name).length, 1);
  // The one before them is in the list of people.
  assert.deepEqual(all("listitem").map(({ level }) => level).slice(-2), [1, 2]);
  assert.ok(all("StaticText").some(({ name }) => name.trim() === "•"));
  assert.equal(all("toolbar").length, 1);
  // The connection, and pictures on their way.
  assert.equal(all("status").length, 2);
  // Someone else's caret and its label are drawn, not said. Their name is
  // read once, in the list of people here.
  await lin.select(2);
  await until("the other caret", () => ada.run(`!!document.querySelector(".caret")`));
  const names = (await ada.call("Accessibility.getFullAXTree")).nodes.filter((node) => !node.ignored && node.role.value === "StaticText" && node.name?.value === "Lin Clark");
  assert.ok(names.length <= 1, `the name is read ${names.length} times`);
};

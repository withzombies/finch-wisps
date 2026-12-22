// Pictures: pasted, dropped and chosen, described, resized, and refused.
import assert from "node:assert/strict";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { sleep, until } from "./harness.mjs";
import { changeRole, pair, same, writer } from "./people.mjs";
import { give, looks, outline, picture, png } from "./files.mjs";

const loaded = (page, count) => until(`${count} pictures`, () => page.run(`(() => { const all = [...document.querySelectorAll(".sheet:not(.preview) .picture")]; return all.length === ${count} && all.every((each) => each.complete && each.naturalWidth > 0); })()`));

export const picturesInText = async (world) => {
  const { ada, lin } = await pair(world);
  await ada.type("one two");
  await ada.select(3);
  await give(ada, [png("a.png", 300, 200), png("b.png", 60, 40, [150, 40, 40])]);
  await looks(ada, "one[300][60] two");
  await loaded(ada, 2);
  await loaded(lin, 2);
  // The caret came along, and typing goes on after them.
  await ada.type("!");
  await looks(lin, "one[300][60]! two");
  await ada.clickOn(".picture");
  await until("a frame", () => ada.run(`!!document.querySelector(".frame .grip")`));
  assert.equal(await ada.run(`document.querySelector("#tool-image").getAttribute("aria-pressed")`), "true");
  await ada.click("Picture");
  await ada.fill("#picture-alt", "A green hill");
  await ada.fill("#picture-width", "150");
  await ada.press("Enter");
  await looks(lin, "one[A green hill 150][60]! two");
  // And with the mouse.
  const grip = await until("the grip", () => ada.run(`(() => { const box = document.querySelector(".grip")?.getBoundingClientRect(); return box && Math.abs(document.querySelector(".frame").getBoundingClientRect().width - 150) < 1 && { x: box.left + 8, y: box.top + 8 }; })()`));
  await ada.call("Input.dispatchMouseEvent", { type: "mousePressed", ...grip, button: "left", clickCount: 1 });
  await ada.call("Input.dispatchMouseEvent", { type: "mouseMoved", x: grip.x + 50, y: grip.y, button: "left", buttons: 1 });
  await ada.call("Input.dispatchMouseEvent", { type: "mouseReleased", x: grip.x + 50, y: grip.y, button: "left", clickCount: 1 });
  await looks(lin, "one[A green hill 200][60]! two");
  await ada.press("Mod+Z");
  await looks(lin, "one[A green hill 150][60]! two");
  // Deleted, brought back, copied and commented on like any other character.
  await ada.clickOn(".picture");
  await ada.press("Backspace");
  await looks(lin, "one[60]! two");
  await ada.press("Mod+Z");
  await looks(lin, "one[A green hill 150][60]! two");
  await lin.clickOn(".picture");
  await sleep(60);
  const html = await lin.run(`(() => { const data = new DataTransfer(); document.querySelector(".text").dispatchEvent(new ClipboardEvent("copy", { clipboardData: data, bubbles: true, cancelable: true })); return data.getData("text/html"); })()`);
  await lin.select(0);
  await lin.paste({ "text/html": html });
  await looks(ada, "[A green hill 150]one[A green hill 150][60]! two");
  await loaded(ada, 3);
  await lin.clickOn(".picture");
  await lin.click("Comment");
  await lin.sees("[picture]");
  await lin.fill("#new-comment", "Which hill?");
  await lin.press("Mod+Enter");
  await until("the mark", () => ada.run(`!!document.querySelector(".anchor.open .picture")`));
  await same(ada, lin);
};

export const picturesThatFail = async (world) => {
  const ada = await writer(world);
  await ada.type("text");
  await give(ada, [{ name: "a.png", type: "image/png", data: Buffer.from("<svg onload='alert(1)'/>").toString("base64") }]);
  await ada.sees("Could not add a.png. It is not a picture that this browser can read.");
  await ada.click("Dismiss");
  // Without a server it says so, and trying again carries on where it was.
  await ada.run(`(() => { const { open } = XMLHttpRequest.prototype; XMLHttpRequest.prototype.open = function (method, url) { return open.call(this, method, url.includes("images") && !window.mended ? "http://127.0.0.1:1/" : url); }; })()`);
  await ada.select(2);
  await give(ada, [png("b.png", 40, 30)]);
  await ada.sees("Could not add b.png. The server cannot be reached.");
  await ada.select(0);
  await ada.type("more ");
  await ada.run(`window.mended = true`);
  await ada.click("Try again");
  await looks(ada, "more te[40]xt");
  assert.equal(await ada.caret(), 5);
  world.problems.length = 0;
};

export const picturesFromElsewhere = async (world) => {
  const ada = await writer(world);
  // A chosen file.
  const path = join(world.work, "chosen.png");
  writeFileSync(path, Buffer.from(picture(50, 50), "base64"));
  await ada.call("DOM.enable");
  await ada.call("Page.setInterceptFileChooserDialog", { enabled: true });
  await ada.click("Picture");
  await until("the file field", () => ada.run(`!!document.querySelector("folio-editor > input[type=file]")`));
  const { root } = await ada.call("DOM.getDocument");
  const { nodeId } = await ada.call("DOM.querySelector", { nodeId: root.nodeId, selector: "folio-editor > input[type=file]" });
  await ada.call("DOM.setFileInputFiles", { files: [path], nodeId });
  await looks(ada, "[50]");
  // Pasted HTML keeps the pictures it brings along and leaves out the others.
  await ada.paste({ "text/html": `<p>A <img src="data:image/png;base64,${picture(30, 20)}" alt="dot"> and <img src="https://evil.test/spy.png"> end</p>` });
  await looks(ada, "[50]A [dot 30] and end");
  await ada.sees("left out, because this page cannot copy from other sites");
  await ada.click("Dismiss");
  // From one document to another it is a new copy, with its own permissions.
  const html = await ada.run(`document.querySelector(".text").innerHTML`);
  await ada.go("/");
  await ada.click("New document");
  await ada.ready();
  await ada.select(0);
  await ada.paste({ "text/html": html });
  await looks(ada, "[50]A [dot 30] and end");
  await loaded(ada, 2);
  assert.equal(await ada.run(`document.querySelector(".picture").src.includes(location.pathname.split("/")[2])`), true);
  // A dropped photograph is turned the right way, and says nothing about where.
  const photo = await ada.run(`(async () => {
    const canvas = Object.assign(document.createElement("canvas"), { width: 80, height: 40 });
    canvas.getContext("2d").fillRect(0, 0, 40, 40);
    const plain = new Uint8Array(await (await new Promise((done) => canvas.toBlob(done, "image/jpeg"))).arrayBuffer());
    const exif = [0x45, 0x78, 0x69, 0x66, 0, 0, 0x4d, 0x4d, 0, 0x2a, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0];
    return btoa(String.fromCharCode(...plain.slice(0, 2), 0xff, 0xe1, 0, exif.length + 2, ...exif, ...plain.slice(2)));
  })()`);
  const at = await ada.run(`(() => { const range = document.createRange(); range.selectNodeContents(document.querySelector(".text p")); const box = [...range.getClientRects()].pop(); return { x: box.right - 1, y: box.top + box.height / 2 }; })()`);
  await give(ada, [{ name: "p.jpg", type: "image/jpeg", data: photo }], at);
  await looks(ada, "[50]A [dot 30] and end[40]");
  assert.equal(await ada.run(`fetch(document.querySelector(".picture:last-of-type").src).then((reply) => reply.arrayBuffer()).then((data) => new TextDecoder("latin1").decode(data).includes("Exif"))`), false);
};

export const picturesNeedPermission = async (world) => {
  const { ada, lin } = await pair(world, "commenter");
  await give(ada, [png("a.png", 30, 30)]);
  await loaded(lin, 1);
  // From a commenter it is a suggestion, and from a reader nothing.
  await give(lin, [png("b.png", 20, 30)]);
  await looks(ada, "[30][20]");
  assert.equal(await ada.run(`document.querySelector("ins .picture").width`), 20);
  await changeRole(ada, "lin", "viewer");
  await until("a page to read", () => lin.run(`document.querySelector(".text").contentEditable === "false"`));
  await give(lin, [png("c.png", 10, 30)]);
  await sleep(200);
  assert.equal(await outline(lin), "[30][20]");
  const source = await lin.run(`document.querySelector(".picture").src`);
  const get = () => lin.run(`fetch(${JSON.stringify(source)}, { cache: "reload" }).then((reply) => reply.status)`);
  assert.equal(await get(), 200);
  await changeRole(ada, "lin", null);
  assert.equal(await get(), 404);
  world.problems.length = 0;
};

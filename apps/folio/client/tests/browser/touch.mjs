// A phone, as far as Chrome can pretend: touches instead of a mouse, a small
// screen, and a keyboard on it that composes words instead of pressing keys.
import assert from "node:assert/strict";
import { sleep, until } from "./harness.mjs";
import { writer } from "./people.mjs";

const phone = { width: 390, height: 844 };

const tap = async (page, selector) => {
  const point = await until(selector, () => page.run(`(() => { const box = document.querySelector(${JSON.stringify(selector)})?.getBoundingClientRect(); return box && box.width && { x: box.left + box.width / 2, y: box.top + box.height / 2 }; })()`));
  await tapAt(page, point);
};
const tapAt = (page, { x, y }) => page.call("Input.synthesizeTapGesture", { x, y, gestureSourceType: "touch" });

// A word grows letter by letter as one composition, then is settled. Phones
// report the keys themselves as 229, which says nothing.
const write = async (page, word, ending = "") => {
  for (let size = 1; size <= word.length; size++) {
    await page.call("Input.dispatchKeyEvent", { type: "rawKeyDown", key: "Unidentified", windowsVirtualKeyCode: 229 });
    await page.compose(word.slice(0, size));
  }
  await page.insert(word + ending);
};

const holder = async (world) => {
  const ada = await writer(world, "ada", "Ada Lovelace", phone);
  await ada.call("Emulation.setTouchEmulationEnabled", { enabled: true, maxTouchPoints: 5 });
  return ada;
};
const text = (page, wanted) => until(JSON.stringify(wanted), async () => (await page.text()) === wanted)
  .catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await page.text())}`); });

export const writingOnAPhone = async (world) => {
  const ada = await holder(world);
  await tap(ada, ".text");
  await until("the focus", () => ada.run(`document.activeElement.classList.contains("text")`));
  await write(ada, "Helo", " ");
  await text(ada, "Helo ");
  // Taking a suggestion replaces a word that was already settled.
  await ada.call("Input.imeSetComposition", { text: "Hello", selectionStart: 5, selectionEnd: 5, replacementStart: 0, replacementEnd: 4 });
  await ada.insert("Hello");
  await text(ada, "Hello ");
  await ada.select(6);
  await write(ada, "wide");
  await ada.press("Enter");
  await write(ada, "world");
  await text(ada, "Hello wide\nworld");
  await ada.press("Backspace");
  await text(ada, "Hello wide\nworl");
  // Changing one's mind in the middle of a word.
  await ada.compose("d");
  await ada.compose("ds");
  await ada.compose("d");
  await ada.insert("d");
  await text(ada, "Hello wide\nworld");
  await ada.selectWords("wide");
  await tap(ada, "#tool-bold");
  await until("bold", async () => (await ada.html()).includes("<strong>wide</strong>"));
  assert.ok(await ada.run(`document.activeElement.classList.contains("text")`), "the keyboard must stay open");
  await tap(ada, "#undo, #tool-undo");
  await until("undone", async () => !(await ada.html()).includes("<strong>"));
};

export const theKeyboardDoesNotHideTheCaret = async (world) => {
  const ada = await holder(world);
  await ada.paste({ "text/plain": Array.from({ length: 60 }, (_, index) => `Line ${index}`).join("\n") });
  const caret = () => ada.run(`(() => { const range = getSelection().getRangeAt(0); return (range.getClientRects()[0] ?? range.startContainer.getBoundingClientRect()).bottom; })()`);
  await ada.run(`scrollTo(0, 0)`);
  // A line near the bottom of the screen.
  const point = await ada.run(`(() => { const line = [...document.querySelectorAll(".text > :not(.list), .text > .list > *")].findLast((each) => each.getBoundingClientRect().bottom < innerHeight - 20); const range = document.createRange(); range.selectNodeContents(line); const box = range.getBoundingClientRect(); return { x: box.left + 10, y: box.top + box.height / 2 }; })()`);
  await tapAt(ada, point);
  await until("the caret", async () => (await caret()) > 700);
  // Some keyboards shrink the page, as on Android.
  await ada.look({ width: phone.width, height: 460 });
  await until("the caret above the keyboard", async () => (await caret()) < 460);
  await ada.look(phone);
  await sleep(100);
  await ada.run(`scrollTo(0, 0)`);
  await tapAt(ada, point);
  await until("the caret", async () => (await caret()) > 700);
  // Others cover it, as on an iPhone. The page only learns of a smaller view.
  await ada.run(`(() => { Object.defineProperty(visualViewport, "height", { value: 460, configurable: true }); visualViewport.dispatchEvent(new Event("resize")); })()`);
  await until("the caret above the keyboard", async () => (await caret()) < 460);
};

export const everythingFitsAPhone = async (world) => {
  const ada = await holder(world);
  await ada.type("Some words");
  const wide = () => ada.run(`document.documentElement.scrollWidth - innerWidth`);
  for (const width of [390, 320]) {
    await ada.look({ width, height: 700 });
    assert.ok((await wide()) <= 0, `the page is wider than a screen of ${width}`);
    for (const panel of ["Comments and suggestions", "Version history", "Activity"]) {
      await ada.click(panel.split(" and ")[0]);
      await until(panel, () => ada.run(`document.querySelector("#side-title")?.textContent === ${JSON.stringify(panel)}`));
      assert.ok((await wide()) <= 0, `${panel} is wider than a screen of ${width}`);
      await ada.click("Close panel");
    }
  }
  // Big enough for a finger, by the accessibility guidelines' least measure.
  const small = await ada.run(`[...document.querySelectorAll("button, select, input, a")].filter((each) => each.getClientRects().length).filter((each) => { const { width, height } = each.getBoundingClientRect(); return width < 24 || height < 24; }).map((each) => each.outerHTML.slice(0, 80))`);
  assert.deepEqual(small, []);
};

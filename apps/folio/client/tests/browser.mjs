// Drive real browser tabs against a real server. Needs Chrome and a built folio
// binary and client. Run from the workspace root:
//   node apps/folio/client/tests/browser.mjs [part of a scenario's name]
// Set BROWSER to firefox, webkit or safari for another browser than Chrome.
// The scenarios are in browser/. Each has a server and a database of its own.
import assert from "node:assert/strict";
import { Unsupported } from "./browser/harness.mjs";
import { worldFor } from "./browser/engines.mjs";
import * as writing from "./browser/writing.mjs";
import * as together from "./browser/together.mjs";
import * as around from "./browser/around.mjs";
import * as safe from "./browser/safe.mjs";

const scenarios = [writing, together, around, safe].flatMap((module) => Object.entries(module));
const World = await worldFor(process.env.BROWSER ?? "chrome");
let failed = 0;
const run = async ([name, scenario]) => {
  const title = name.replace(/[A-Z]/g, (letter) => ` ${letter.toLowerCase()}`);
  const world = await World.start();
  try {
    await scenario(world);
    assert.deepEqual(world.problems, []);
    console.log(`ok      ${title}`);
  } catch (error) {
    // Not every browser lets a test do everything.
    if (error instanceof Unsupported) return console.log(`skipped ${title}: ${error.message}`);
    failed++;
    console.log(`FAILED  ${title}\n${error.stack}\n${world.problems.join("\n")}`);
  } finally {
    await world.end();
  }
};
const wanted = scenarios.filter(([name]) => !process.argv[2] || name.replace(/[A-Z]/g, (l) => ` ${l.toLowerCase()}`).includes(process.argv[2]));
// The one that measures speed runs alone, and the rest a few at a time.
const alone = wanted.filter(([name]) => name.toLowerCase().includes("longdocument"));
const rest = wanted.filter((scenario) => !alone.includes(scenario));
for (const scenario of alone) await run(scenario);
await Promise.all(Array.from({ length: World.together }, async () => { while (rest.length) await run(rest.shift()); }));
process.exit(failed ? 1 : 0);

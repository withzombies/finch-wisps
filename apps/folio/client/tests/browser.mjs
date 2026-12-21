// Drive real browser tabs against a real server. Needs Chrome and a built folio
// binary and client. Run from the workspace root:
//   node apps/folio/client/tests/browser.mjs [part of a scenario's name]
// The scenarios are in browser/. Each has a server and a database of its own.
import assert from "node:assert/strict";
import { World } from "./browser/harness.mjs";
import * as writing from "./browser/writing.mjs";
import * as together from "./browser/together.mjs";
import * as suggesting from "./browser/suggesting.mjs";
import * as around from "./browser/around.mjs";
import * as accounts from "./browser/accounts.mjs";
import * as tables from "./browser/tables.mjs";
import * as pictures from "./browser/pictures.mjs";
import * as exports from "./browser/exports.mjs";

const scenarios = [writing, together, suggesting, around, accounts, tables, pictures, exports].flatMap((module) => Object.entries(module));
let failed = 0;
const run = async ([name, scenario]) => {
  const title = name.replace(/[A-Z]/g, (letter) => ` ${letter.toLowerCase()}`);
  const world = await World.start();
  try {
    await scenario(world);
    assert.deepEqual(world.problems, []);
    console.log(`ok      ${title}`);
  } catch (error) {
    failed++;
    console.log(`FAILED  ${title}\n${error.stack}\n${world.problems.join("\n")}`);
  } finally {
    await world.end();
  }
};
const wanted = scenarios.filter(([name]) => !process.argv[2] || name.replace(/[A-Z]/g, (l) => ` ${l.toLowerCase()}`).includes(process.argv[2]));
// The one that measures speed runs alone, and the rest four at a time.
const alone = wanted.filter(([name]) => name.toLowerCase().includes("longdocument"));
const rest = wanted.filter((scenario) => !alone.includes(scenario));
for (const scenario of alone) await run(scenario);
await Promise.all([1, 2, 3, 4].map(async () => { while (rest.length) await run(rest.shift()); }));
process.exit(failed ? 1 : 0);

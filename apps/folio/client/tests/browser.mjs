// Drive real browser tabs against a real server. Needs Chrome and a built folio
// binary and client. Run from the workspace root:
//   node apps/folio/client/tests/browser.mjs [part of a scenario's name]
// The scenarios are in browser/. Each has a server and a database of its own.
import assert from "node:assert/strict";
import { World } from "./browser/harness.mjs";
import * as writing from "./browser/writing.mjs";
import * as together from "./browser/together.mjs";
import * as around from "./browser/around.mjs";

const scenarios = [writing, together, around].flatMap((module) => Object.entries(module));
let failed = 0;
for (const [name, scenario] of scenarios) {
  const title = name.replace(/[A-Z]/g, (letter) => ` ${letter.toLowerCase()}`);
  if (process.argv[2] && !title.includes(process.argv[2])) continue;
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
}
process.exit(failed ? 1 : 0);

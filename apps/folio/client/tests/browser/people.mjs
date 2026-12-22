// Steps that many scenarios begin with.
import { until } from "./harness.mjs";

// Someone with a new document open.
export const writer = async (world, name = "ada", display = "Ada Lovelace", options) => {
  const page = await world.signUp(name, display, "/", options);
  await page.click("New document");
  await page.ready();
  page.address = await page.run("location.pathname");
  await page.select(0);
  return page;
};

export const share = async (page, name, role) => {
  await page.click("Share");
  await until("the sharing form", () => page.run(`!!document.querySelector("#share-name")`));
  await page.fill("#share-name", name);
  await page.choose(".share-form select", role);
  await page.click("Add");
  await page.sees("can now open this document");
  await page.click("Close");
  await until("the dialog to close", () => page.run(`!document.querySelector("dialog")`));
};

export const changeRole = (page, name, role) => page.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/sharing", { method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ name: ${JSON.stringify(name)}, role: ${role ? `{ case: ${JSON.stringify(role)} }` : "null"} }) }).then((reply) => reply.status)`);

// The document as it is on the server now, named by what has been seen.
export const versionNow = (page) => page.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/versions").then((reply) => reply.json()).then((all) => ({ seen: Object.assign({}, ...all.map((version) => version.seen)) }))`);

export const viewVersion = (page, version, base = null) => page.run(`fetch("/api/documents/" + location.pathname.split("/")[2] + "/versions/view", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(${JSON.stringify({ version, base })}) }).then((reply) => reply.json())`);

// Edits made seconds apart are one version, so make the page's next questions
// ask for this version whichever is chosen.
export const askFor = (page, version, base = null) => page.run(`{ const real = XMLHttpRequest.prototype.send; XMLHttpRequest.prototype.send = function (body) { return real.call(this, String(body).includes('"version"') ? ${JSON.stringify(JSON.stringify({ version, base }))} : body); }; }`);

// Two people in one document.
export const pair = async (world, role = "editor") => {
  const ada = await writer(world);
  const lin = await world.signUp("lin", "Lin Clark");
  await share(ada, "lin", role);
  await lin.go(ada.address);
  await lin.ready();
  await ada.select(0);
  return { ada, lin };
};

export const both = (a, b, text) => until(JSON.stringify(text), async () => (await a.text()) === text && (await b.text()) === text)
  .catch(async (error) => { throw new Error(`${error.message}\n  a: ${JSON.stringify(await a.text())}\n  b: ${JSON.stringify(await b.text())}`); });

export const same = async (a, b) => {
  await until("matching pages", async () => (await a.text()) === (await b.text()));
  const look = (page) => page.run(`document.querySelector(".text").innerHTML.replaceAll(" open", "").replaceAll(" active", "")`);
  await until("matching looks", async () => (await look(a)) === (await look(b)));
  return a.text();
};

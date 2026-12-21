// Accounts and the links that arrive by mail. The server saves its letters in a
// folder, and these scenarios open the links they find there.
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { until } from "./harness.mjs";
import { writer } from "./people.mjs";

// The path of the link to `page` in the `count`th letter to `address`.
const linkTo = (world, address, page, count = 1) => until(`letter ${count} to ${address}`, () => {
  const folder = join(world.work, "db.sqlite-mail");
  if (!existsSync(folder)) return false;
  const letters = readdirSync(folder).filter((name) => name.endsWith(".eml")).sort()
    // Letters with other than ASCII are quoted-printable, which breaks long lines.
    .map((name) => readFileSync(join(folder, name), "utf8").replace(/=\r?\n/g, ""))
    .filter((text) => text.includes(`To: ${address}`) && text.includes(`/${page}#`));
  return letters[count - 1]?.match(new RegExp(`http://[^/]+(/${page}#[a-z0-9.]+)`))[1];
});

const at = (page, path) => until(`the page ${path}`, () => page.run(`location.pathname === ${JSON.stringify(path)}`));
const field = (page, id) => until(`the field ${id}`, () => page.run(`!!document.querySelector("#${id}")`));

const signIn = async (page, name, password) => {
  await field(page, "name");
  await page.fill("#name", name);
  await page.fill("#password", password);
  await page.click("Sign in");
};

const confirmAddress = async (world, page, address) => {
  await page.go("/account");
  await field(page, "address");
  await page.fill("#address", address);
  await page.fill("#address-password", "correct horse battery");
  await page.click("Send a link to confirm");
  await page.sees(`Open the link we sent to ${address}`);
  const mail = await world.open(await linkTo(world, address, "confirm"), await world.person());
  await mail.click("Confirm this address");
  await mail.sees("Address confirmed");
};

export const aForgottenPasswordIsReplacedByMail = async (world) => {
  const ada = await world.signUp("ada", "Ada Lovelace");
  await confirmAddress(world, ada, "ada@example.com");
  await ada.go("/account");
  await ada.sees("ada@example.com");

  const lost = await world.open("/login", await world.person());
  await lost.click("Forgot your password?");
  await field(lost, "address");
  await lost.fill("#address", "ada@example.com");
  await lost.click("Send me a link");
  await lost.sees("Look in your inbox");
  const link = await linkTo(world, "ada@example.com", "reset");
  await lost.go(link);
  await field(lost, "password");
  await lost.fill("#password", "a brand new password");
  await lost.click("Change password");
  await lost.sees("Sign in as ada");
  await lost.click("Sign in");
  await signIn(lost, "ada", "a brand new password");
  await at(lost, "/");
  // The browser that was signed in is not any more, and the link is spent.
  await ada.go("/account");
  await at(ada, "/login");
  const again = await world.open(link, await world.person());
  await field(again, "password");
  await again.fill("#password", "one more password");
  await again.click("Change password");
  await again.sees("This link has been used");
};

export const anInvitationWaitsForAnAccount = async (world) => {
  const ada = await writer(world);
  await ada.click("Share");
  await field(ada, "share-name");
  await ada.fill("#share-name", "lin@example.com");
  await ada.choose(".share-form select", "commenter");
  await ada.click("Add");
  await ada.sees("An invitation is on its way to lin@example.com");
  await ada.sees("Invited by email");
  const link = await linkTo(world, "lin@example.com", "invite");

  const lin = await world.open(link, await world.person());
  await lin.sees("Ada Lovelace invites you to read and comment on this document");
  await lin.click("Continue");
  await at(lin, "/login");
  await lin.click("New here");
  await lin.fill("#name", "lin");
  await lin.fill("#display", "Lin Clark");
  await lin.fill("#password", "correct horse battery");
  await lin.click("Create account");
  await lin.sees("You are signed in as Lin Clark");
  await lin.click("Accept as Lin Clark");
  await at(lin, ada.address);
  await lin.ready();

  const late = await world.open(link, await world.person());
  await late.sees("This invitation cannot be opened");
};

export const anInvitationCanBeWithdrawn = async (world) => {
  const ada = await writer(world);
  await ada.click("Share");
  await field(ada, "share-name");
  await ada.fill("#share-name", "lin@example.com");
  await ada.click("Add");
  await ada.sees("Invited by email");
  const link = await linkTo(world, "lin@example.com", "invite");
  await ada.click("Withdraw");
  await until("the invitation to go", () => ada.run(`!document.body.innerText.includes("Invited by email")`));
  const lin = await world.signUp("lin", "Lin Clark");
  await lin.go(link);
  await lin.sees("This invitation cannot be opened");
};

export const otherBrowsersAreSignedOutAndTheirDocumentsClose = async (world) => {
  const ada = await writer(world);
  const phone = await world.open("/login", await world.person());
  await signIn(phone, "ada", "correct horse battery");
  await at(phone, "/");
  await phone.go(ada.address);
  await phone.ready();
  await ada.go("/account");
  await field(ada, "display");
  await ada.fill("#display", "Ada L.");
  await ada.click("Save names");
  await ada.sees("Saved.");
  await ada.click("Sign out other browsers");
  await ada.sees("Your other browsers are signed out.");
  // The open document stops taking changes without a reload.
  await until("the phone to lose its place", () => phone.run(`location.pathname.startsWith("/login") || /signed out|sign in/i.test(document.body.innerText)`));
  await ada.go(ada.address);
  await ada.ready();
  assert.equal(await phone.run(`fetch("/api/me").then((reply) => reply.status)`), 401);
};

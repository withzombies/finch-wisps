// Which browser the scenarios run in. Each file is loaded only when asked for,
// since some need a browser or a package that may be missing.
import { World } from "./harness.mjs";

export const worldFor = async (name) => {
  if (name === "chrome") return World;
  if (name === "firefox") return (await import("./firefox.mjs")).FirefoxWorld;
  if (name === "webkit") return (await import("./webkit.mjs")).WebKitWorld;
  if (name === "safari") return (await import("./safari.mjs")).SafariWorld;
  throw new Error(`BROWSER is ${name}, but only chrome, firefox, webkit and safari are known`);
};

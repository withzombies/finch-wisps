// Just enough of Firefox's Marionette protocol to run an input method: one TCP
// connection carrying `length:[type, id, command, arguments]`.
import { readFileSync } from "node:fs";
import { connect } from "node:net";
import { join } from "node:path";
import { until } from "./harness.mjs";

// Runs inside the browser itself, where the text input processor lives. The
// page then sees the same events as from a real input method.
const composing = `
  const [text, settle] = arguments;
  const window = Services.wm.getMostRecentWindow("navigator:browser");
  const tip = window.folioInput ??= Cc["@mozilla.org/text-input-processor;1"].createInstance(Ci.nsITextInputProcessor);
  if (!tip.beginInputTransactionForTests(window)) throw new Error("no input method");
  if (settle) return tip.commitCompositionWith(text);
  if (!text) return tip.cancelComposition();
  tip.setPendingCompositionString(text);
  tip.appendClauseToPendingComposition(text.length, tip.ATTR_RAW_CLAUSE);
  tip.setCaretInPendingComposition(text.length);
  return tip.flushPendingComposition();
`;

// Fills the clipboard, which belongs to this Firefox alone while it has no
// windows on a screen.
const copying = `
  const [data] = arguments;
  const transfer = Cc["@mozilla.org/widget/transferable;1"].createInstance(Ci.nsITransferable);
  transfer.init(null);
  for (const [type, value] of Object.entries(data)) {
    const text = Cc["@mozilla.org/supports-string;1"].createInstance(Ci.nsISupportsString);
    text.data = value;
    transfer.addDataFlavor(type);
    transfer.setTransferData(type, text);
  }
  Services.clipboard.setData(transfer, null, Ci.nsIClipboard.kGlobalClipboard);
`;

export class Marionette {
  constructor(profile) { this.profile = profile; this.waiting = new Map(); this.calls = 0; }

  // Resolves with where the new session listens for BiDi.
  async start(capabilities) {
    const port = await until("Marionette", () => Number(readFileSync(join(this.profile, "MarionetteActivePort"), "utf8")));
    this.socket = connect(port, "127.0.0.1");
    let data = Buffer.alloc(0);
    this.socket.on("data", (more) => {
      data = Buffer.concat([data, more]);
      for (;;) {
        const colon = data.indexOf(58);
        const size = Number(data.subarray(0, colon));
        if (colon < 0 || data.length < colon + 1 + size) return;
        const message = JSON.parse(data.subarray(colon + 1, colon + 1 + size));
        data = data.subarray(colon + 1 + size);
        // The first message is a greeting.
        if (!Array.isArray(message)) continue;
        const [, id, error, result] = message;
        const { done, fail } = this.waiting.get(id);
        if (error) fail(new Error(error.message)); else done(result);
      }
    });
    const { capabilities: { webSocketUrl } } = await this.send("WebDriver:NewSession", capabilities);
    await this.send("Marionette:SetContext", { value: "chrome" });
    return webSocketUrl;
  }

  send(command, parameters) {
    return new Promise((done, fail) => {
      const id = ++this.calls;
      this.waiting.set(id, { done, fail });
      const text = JSON.stringify([0, id, command, parameters]);
      this.socket.write(`${Buffer.byteLength(text)}:${text}`);
    });
  }

  compose(text, settle) { return this.send("WebDriver:ExecuteScript", { script: composing, args: [text, settle] }); }

  copy(data) { return this.send("WebDriver:ExecuteScript", { script: copying, args: [data] }); }

  close() { this.socket?.destroy(); }
}

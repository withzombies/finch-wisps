// Small files for the scenarios to paste, drop and choose.
import { deflateSync } from "node:zlib";
import { until } from "./harness.mjs";

const crc = (bytes) => {
  let sum = ~0;
  for (const byte of bytes) { sum ^= byte; for (let bit = 0; bit < 8; bit++) sum = (sum >>> 1) ^ (sum & 1 ? 0xedb88320 : 0); }
  return ~sum >>> 0;
};
const chunk = (name, data) => {
  const body = Buffer.concat([Buffer.from(name), data]);
  const [size, sum] = [Buffer.alloc(4), Buffer.alloc(4)];
  size.writeUInt32BE(data.length);
  sum.writeUInt32BE(crc(body));
  return Buffer.concat([size, body, sum]);
};

// A PNG with a gentle slope of colour, in base64.
export const picture = (width, height, [red, green, blue] = [40, 120, 100]) => {
  const size = Buffer.alloc(13);
  size.writeUInt32BE(width, 0);
  size.writeUInt32BE(height, 4);
  size.set([8, 2, 0, 0, 0], 8);
  const rows = Buffer.alloc((width * 3 + 1) * height);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) rows.set([red + (90 * x) / width, green + (90 * y) / height, blue], y * (width * 3 + 1) + 1 + x * 3);
  return Buffer.concat([Buffer.from("89504e470d0a1a0a", "hex"), chunk("IHDR", size), chunk("IDAT", deflateSync(rows)), chunk("IEND", Buffer.alloc(0))]).toString("base64");
};

// A ZIP archive of `{ name: text }`, in base64, with nothing squeezed.
export const zip = (files) => {
  const number = (size, values) => { const made = Buffer.alloc(size); for (const [at, bytes, value] of values) made.writeUIntLE(value, at, bytes); return made; };
  const [bodies, index] = [[], []];
  let start = 0;
  for (const [title, text] of Object.entries(files)) {
    const [name, data] = [Buffer.from(title), Buffer.from(text)];
    const facts = (at) => [[at, 4, crc(data)], [at + 4, 4, data.length], [at + 8, 4, data.length], [at + 12, 2, name.length]];
    bodies.push(number(30, [[0, 4, 0x04034b50], ...facts(14)]), name, data);
    index.push(number(46, [[0, 4, 0x02014b50], ...facts(16), [42, 4, start]]), name);
    start += 30 + name.length + data.length;
  }
  const size = index.reduce((sum, each) => sum + each.length, 0);
  const count = Object.keys(files).length;
  return Buffer.concat([...bodies, ...index, number(22, [[0, 4, 0x06054b50], [8, 2, count], [10, 2, count], [12, 4, size], [16, 4, start]])]).toString("base64");
};

const asFile = ({ name, type, data }) => `new File([Uint8Array.from(atob(${JSON.stringify(data)}), (c) => c.charCodeAt(0))], ${JSON.stringify(name)}, { type: ${JSON.stringify(type)} })`;

// Paste files, or drop them at a place on the screen.
export const give = (page, files, at, texts = {}) => page.run(`(() => {
  const data = new DataTransfer();
  for (const file of [${files.map(asFile).join(", ")}]) data.items.add(file);
  for (const [type, value] of Object.entries(${JSON.stringify(texts)})) data.setData(type, value);
  const target = document.querySelector(".text");
  const at = ${JSON.stringify(at ?? null)};
  const event = at ? new DragEvent("drop", { dataTransfer: data, clientX: at.x, clientY: at.y, bubbles: true, cancelable: true })
    : new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true });
  // Firefox leaves the files out of an event that a script makes.
  if (!at) Object.defineProperty(event, "clipboardData", { value: data });
  target.dispatchEvent(event);
})()`);

export const png = (name, width, height, colour) => ({ name, type: "image/png", data: picture(width, height, colour) });

// The document on the page, with pictures as [alt width] and each table as rows.
export const outline = (page, sheet = ".sheet:not(.preview)") => page.run(`(() => {
  const words = (node) => node.nodeType === 3 ? node.data : node.localName === "img" ? "[" + [node.alt, node.width].filter(Boolean).join(" ") + "]" : [...node.childNodes].map(words).join("");
  const parts = (node) => [...node.children].flatMap((each) => each.classList.contains("list") ? [...each.children] : [each]);
  const table = (node) => [...node.querySelectorAll("tr")].map((row) => [...row.children].map((cell) => (cell.localName === "th" ? "#" : "") + parts(cell).map(words).join("+")).join("|")).join("/");
  return parts(document.querySelector(${JSON.stringify(sheet)} + " .text")).map((each) => each.className === "grid" ? table(each) : words(each)).join(";");
})()`);

export const looks = (page, wanted, sheet) => until(JSON.stringify(wanted), async () => (await outline(page, sheet)) === wanted)
  .catch(async (error) => { throw new Error(`${error.message}, got ${JSON.stringify(await outline(page, sheet))}`); });

export const cell = (row, column) => `.sheet:not(.preview) .grid tr:nth-child(${row}) > :nth-child(${column}) > :last-child`;

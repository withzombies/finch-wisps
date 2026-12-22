// Reads the files in a ZIP archive, which is what a Word document is. The
// browser does the inflating. An archive can hold far more than its size
// suggests, so there is a limit on what comes out.

const maxUnzipped = 134_217_728;

const unzip = async (blob) => {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  const view = new DataView(bytes.buffer);
  const damaged = () => new Error("The file is damaged.");
  // The index is at the end, before a comment of up to 64 KB.
  let end = bytes.length - 22;
  while (end >= 0 && end > bytes.length - 65_600 && view.getUint32(end, true) !== 0x06054b50) end--;
  if (end < 0 || view.getUint32(end, true) !== 0x06054b50) throw damaged();
  const files = new Map();
  let at = view.getUint32(end + 16, true);
  for (let left = view.getUint16(end + 10, true); left > 0; left--) {
    if (at + 46 > bytes.length || view.getUint32(at, true) !== 0x02014b50) throw damaged();
    const [nameSize, extraSize, commentSize] = [28, 30, 32].map((offset) => view.getUint16(at + offset, true));
    const name = new TextDecoder().decode(bytes.subarray(at + 46, at + 46 + nameSize));
    files.set(name, { method: view.getUint16(at + 10, true), size: view.getUint32(at + 20, true), start: view.getUint32(at + 42, true) });
    at += 46 + nameSize + extraSize + commentSize;
  }
  let room = maxUnzipped;
  const read = async (name) => {
    const file = files.get(name);
    if (!file) return null;
    if (file.start + 30 > bytes.length || view.getUint32(file.start, true) !== 0x04034b50) throw damaged();
    const from = file.start + 30 + view.getUint16(file.start + 26, true) + view.getUint16(file.start + 28, true);
    const packed = bytes.subarray(from, from + file.size);
    if (file.method === 0) return new Blob([packed]);
    if (file.method !== 8) throw damaged();
    const parts = [];
    const reader = new Blob([packed]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();
    for (;;) {
      const { done, value } = await reader.read().catch(() => { throw damaged(); });
      if (done) return new Blob(parts);
      room -= value.length;
      if (room < 0) { reader.cancel().catch(() => {}); throw new Error("It holds more than fits in a document."); }
      parts.push(value);
    }
  };
  return { names: [...files.keys()], read };
};

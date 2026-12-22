// Files from other programs, turned into the same paragraphs as pasted text.
// It all happens in the browser. The server sees ordinary edits and pictures,
// so a file can do no more than the person who opened it.

const maxImportBytes = 52_428_800;
const maxImportText = 2_000_000;

const fileKind = (name) => ({ docx: "word", html: "html", htm: "html", xhtml: "html", md: "markdown", markdown: "markdown", txt: "text", text: "text", zip: "bundle" })[/\.([a-z]+)$/i.exec(name)?.[1].toLowerCase()];

// A page may say how it was written, and Windows programs write UTF-16.
const decodeFile = async (blob) => {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  const said = /<meta[^>]+charset=["']?([\w-]+)/i.exec(new TextDecoder("latin1").decode(bytes.subarray(0, 2048)))?.[1];
  const mark = bytes[0] === 0xff && bytes[1] === 0xfe ? "utf-16le" : bytes[0] === 0xfe && bytes[1] === 0xff ? "utf-16be" : null;
  try { return new TextDecoder(mark ?? "utf-8", { fatal: true }).decode(bytes); } catch {
    try { return new TextDecoder(said ?? "windows-1252").decode(bytes); } catch { return new TextDecoder("windows-1252").decode(bytes); }
  }
};

const readFile = async (file) => {
  const kind = fileKind(file.name);
  if (!kind) throw new Error("Folio can read Word documents (.docx), web pages, Markdown and plain text.");
  if (file.size > maxImportBytes) throw new Error(`Files can be up to ${maxImportBytes / 1_048_576} MB.`);
  let paragraphs;
  let [threads, told] = [[], []];
  if (kind === "word") ({ paragraphs, threads, told } = await fromWord(file));
  else if (kind === "html") paragraphs = fromHtml(await decodeFile(file));
  else if (kind === "markdown") paragraphs = fromHtml(markdownToHtml(await decodeFile(file)));
  else if (kind === "text") paragraphs = cleanText((await decodeFile(file)).replace(/\n$/, "")).split("\n").map((text) => ({ runs: text ? [{ text, attributes: {} }] : [], style: {} }));
  else {
    // Markdown with its pictures beside it, as Folio itself saves it.
    const archive = await unzip(file);
    const name = archive.names.filter((each) => fileKind(each) === "markdown").sort((a, b) => a.split("/").length - b.split("/").length)[0];
    if (!name) throw new Error("There is no Markdown in it.");
    paragraphs = fromHtml(markdownToHtml(await decodeFile(await archive.read(name))));
    const folder = name.slice(0, name.lastIndexOf("/") + 1);
    for (const run of paragraphs.flatMap((each) => each.runs)) {
      if (!run.source) continue;
      let path = run.source;
      try { path = decodeURIComponent(path); } catch { /* as it is */ }
      run.source = await archive.read(folder + path.replace(/^\.\//, "")) ?? run.source;
    }
  }
  while (paragraphs.length && !paragraphs[paragraphs.length - 1].runs.length && !paragraphs[paragraphs.length - 1].style.cell) paragraphs.pop();
  if (!paragraphs.length) throw new Error("There is no text in it.");
  if (paragraphs.reduce((sum, each) => sum + 1 + each.runs.reduce((all, run) => all + run.text.length, 0), 0) > maxImportText) throw new Error("It has more text than one document should hold.");
  return { ...toRuns(paragraphs), threads, told };
};

// Chosen on the page that lists documents, for the new one that is about to open.
let importWaiting = null;
document.addEventListener("change", ({ target }) => { if (target.id === "import-file") importWaiting = target.files[0] ?? null; }, true);

// Where each comment of a file is among the runs, counted from the first.
const remarksIn = (runs, threads) => {
  const places = threads.map(() => null);
  let at = 0;
  for (const { text, notes } of runs) {
    const end = at + scalarCount(text);
    for (const each of notes ?? []) places[each] = { from: places[each]?.from ?? at, to: end };
    at = end;
  }
  return threads.map((thread, index) => ({ ...thread, ...(places[index] ?? { from: 0, to: Math.min(1, at) }) }));
};

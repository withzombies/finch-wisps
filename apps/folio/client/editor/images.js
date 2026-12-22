// Pictures on their way in. Each is checked and made ready here, sent to the
// server, and only then put in the document, so that nobody else ever sees a
// picture that is not there. The server decides what it accepts.

const maxImageBytes = 10_485_760;
const maxImageSide = 12000;
const maxImagePixels = 40_000_000;

const sniffImage = (bytes) => {
  const has = (at, text) => [...text].every((char, index) => bytes[at + index] === char.charCodeAt(0));
  if (has(1, "PNG\r\n")) return "png";
  if (bytes[0] === 0xff && bytes[1] === 0xd8) return "jpeg";
  if (has(0, "GIF8")) return "gif";
  return has(0, "RIFF") && has(8, "WEBP") ? "webp" : null;
};

// Photographs say where they were taken and which way up they are. Drawing one
// afresh turns it the right way and leaves the rest behind. The same goes for
// files that are too large or of a kind only this browser knows.
const prepareImage = async (file) => {
  const head = new Uint8Array(await file.slice(0, 65536).arrayBuffer());
  const kind = sniffImage(head);
  const isTagged = kind !== "gif" && new TextDecoder("latin1").decode(head).includes("Exif");
  const bitmap = await createImageBitmap(file).catch(() => null);
  if (!bitmap) throw new Error("It is not a picture that this browser can read.");
  const { width, height } = bitmap;
  const isLarge = file.size > maxImageBytes || Math.max(width, height) > maxImageSide || width * height > maxImagePixels;
  if (kind && !isTagged && !isLarge || kind === "gif") { bitmap.close(); return file; }
  const scale = Math.min(1, 4000 / Math.max(width, height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(width * scale));
  canvas.height = Math.max(1, Math.round(height * scale));
  canvas.getContext("2d").drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  bitmap.close();
  const made = await new Promise((done) => canvas.toBlob(done, kind === "jpeg" ? "image/jpeg" : "image/png", 0.9));
  if (!made) throw new Error("This browser could not make it smaller.");
  return made;
};

const sendImage = (blob, onprogress) => new Promise((done, fail) => {
  const request = new XMLHttpRequest();
  request.open("POST", `${documentPath()}/images`);
  request.setRequestHeader("Content-Type", "application/octet-stream");
  request.timeout = 300_000;
  request.upload.onprogress = ({ loaded, total }) => { if (total) onprogress(loaded / total); };
  request.onerror = () => fail(new Error("The server cannot be reached."));
  request.ontimeout = () => fail(new Error("It took too long."));
  request.onload = () => {
    let answer = null;
    try { answer = JSON.parse(request.responseText); } catch { /* handled below */ }
    const image = request.status === 201 && readImage(answer?.image);
    if (image) {
      dispatchEvent(new CustomEvent("folio-picture", { detail: { hash: image.hash, blob } }));
      return done(answer.image);
    }
    const reason = answer?.error?.reason ?? "something went wrong";
    fail(new Error(`${reason[0].toUpperCase()}${reason.slice(1)}.`));
  };
  request.send(blob);
});

// The bytes behind an address in pasted text. Anything on another site is out
// of reach, and asking for it would tell that site who is pasting.
const fetchPicture = async (source) => {
  if (source instanceof Blob) return source;
  const data = /^data:image\/[a-z+.-]+;base64,([A-Za-z0-9+/=\s]+)$/.exec(source);
  if (data) return new Blob([Uint8Array.from(atob(data[1].replace(/\s/g, "")), (char) => char.charCodeAt(0))]);
  const url = new URL(source, location.href);
  if (url.origin !== location.origin || !/^\/api\/documents\/[\w-]+\/images\/[0-9a-f]{64}$/.test(url.pathname)) throw new Error("It is on another site.");
  const reply = await fetch(url.pathname);
  if (!reply.ok) throw new Error("It could not be copied.");
  return reply.blob();
};

// Work in progress, with a line for each piece of it below the text. `at` is
// where it will go, which moves as people edit. What was selected up to `to` is
// replaced, but only once there is something to replace it with.
class Uploads {
  constructor(editor) {
    this.editor = editor;
    this.jobs = [];
    this.turn = Promise.resolve();
    this.list = document.createElement("div");
    this.list.className = "uploads";
    this.list.setAttribute("role", "status");
  }

  follow(old, next) { for (const job of this.jobs) for (const end of ["at", "to"]) job[end] = old.follow(Math.min(job[end], old.size), next); }

  addFiles(files, { from, to }) {
    for (const [index, file] of [...files].entries()) {
      this.start({ name: file.name || "the picture", at: from, to: index ? from : to, make: async (progress) => [{ text: imageChar, attributes: { image: await sendImage(await prepareImage(file), progress) } }] });
    }
  }

  // Pasted text that has pictures in it. The words go in whatever happens.
  addText({ runs, ending }, { from, to }) {
    const wanted = runs.filter((run) => run.source).length;
    this.start({ name: wanted === 1 ? "a picture" : `${wanted} pictures`, at: from, to, ending, make: (progress) => this.gather(runs, progress) });
  }

  addDocument(file, { from, to }) {
    const job = {
      name: file.name, at: from, to,
      make: async (progress) => {
        const { runs, ending, threads, told } = await readFile(file);
        Object.assign(job, { ending, threads, told });
        return this.gather(runs, progress);
      },
    };
    this.start(job);
  }

  async gather(runs, progress) {
    const wanted = runs.filter((run) => run.source);
    let lost = 0;
    const known = new Map();
    for (const [index, run] of wanted.entries()) {
      try {
        if (!known.has(run.source)) known.set(run.source, await sendImage(await prepareImage(await fetchPicture(run.source)), (part) => progress((index + part) / wanted.length)));
        run.attributes = { ...run.attributes, image: known.get(run.source) };
      } catch {
        lost++;
        run.text = "";
        // A comment on it goes to its neighbour.
        const near = run.notes && (runs.slice(0, runs.indexOf(run)).findLast((each) => each.text && each.text !== "\n") ?? runs.slice(runs.indexOf(run)).find((each) => each.text));
        if (near) near.notes = [...(near.notes ?? []), ...run.notes];
        const [last, next] = [runs[runs.indexOf(run) - 1], runs[runs.indexOf(run) + 1]];
        if (last?.text.endsWith(" ") && next?.text.startsWith(" ")) next.text = next.text.slice(1);
        else if (last && (!next || next.text === "\n")) last.text = last.text.replace(/ $/, "");
      }
    }
    if (lost) this.tell(`${lost === 1 ? "A picture was" : `${lost} pictures were`} left out, because this page cannot copy from other sites or read every kind. Save the picture and insert the file.`);
    return runs.filter((run) => run.text).map(({ text, attributes, notes }) => ({ text, attributes, notes }));
  }

  start(job) {
    this.jobs.push(job);
    job.row = document.createElement("div");
    job.row.className = "upload";
    this.list.append(job.row);
    this.attempt(job);
  }

  attempt(job) {
    const label = document.createElement("span");
    label.textContent = `Adding ${job.name}`;
    const bar = document.createElement("progress");
    bar.setAttribute("aria-label", label.textContent);
    job.row.replaceChildren(label, bar);
    job.row.classList.remove("failed");
    // One after the other, so that they arrive in the order they were chosen.
    this.turn = this.turn.then(async () => {
      try {
        const runs = await job.make((part) => { bar.value = part; });
        if (job.to > job.at) this.editor.intend("remove", { from: job.at, to: job.to });
        this.jobs = this.jobs.filter((each) => each !== job);
        const { at } = job;
        const before = this.editor.shown?.size;
        const size = runs.reduce((sum, run) => sum + scalarCount(run.text), 0);
        if (!this.editor.insertAt(at, { runs, ending: job.ending ?? {} })) throw new Error("You can no longer edit this document.");
        if (job.threads?.length) this.editor.addRemarks(remarksIn(runs, job.threads), runs, at, this.editor.shown.size - before - size);
        if (job.told?.length) this.tell(job.told.join(" "));
        for (const each of this.jobs) if (each.at === at) { each.at += size; each.to = Math.max(each.to, each.at); }
        job.row.remove();
      } catch (error) { this.fail(job, error.message); }
    });
  }

  fail(job, reason) {
    if (!this.jobs.includes(job)) this.jobs.push(job);
    const button = (name, act) => {
      const made = document.createElement("button");
      made.type = "button";
      made.className = "quiet";
      made.textContent = name;
      made.onclick = act;
      return made;
    };
    const label = document.createElement("span");
    label.textContent = `Could not add ${job.name}. ${reason}`;
    job.row.classList.add("failed");
    job.row.replaceChildren(label, button("Try again", () => { this.attempt(job); this.editor.focusText(); }), button("Dismiss", () => {
      this.jobs = this.jobs.filter((each) => each !== job);
      job.row.remove();
      this.editor.focusText();
    }));
  }

  // Something to know, with nothing to do about it.
  tell(words) {
    const row = document.createElement("div");
    row.className = "upload";
    const label = document.createElement("span");
    label.textContent = words;
    const button = document.createElement("button");
    button.type = "button";
    button.className = "quiet";
    button.textContent = "Dismiss";
    button.onclick = () => { row.remove(); this.editor.focusText(); };
    row.append(label, button);
    this.list.append(row);
  }

  choose() { this.ask("image/*", true, (files) => this.addFiles(files, this.editor.range())); }

  chooseDocument() { this.ask(".docx,.html,.htm,.md,.markdown,.txt,.zip", false, ([file]) => this.addDocument(file, this.editor.range())); }

  ask(accept, multiple, take) {
    const field = document.createElement("input");
    field.type = "file";
    Object.assign(field, { accept, multiple, hidden: true });
    field.onchange = () => { if (field.files.length) take([...field.files]); field.remove(); };
    field.oncancel = () => { field.remove(); this.editor.focusText(); };
    this.editor.querySelector("input[type=file]")?.remove();
    this.editor.append(field);
    field.click();
  }
}

// A file dropped beside the text would otherwise replace the page.
for (const name of ["dragover", "drop"]) addEventListener(name, (event) => { if (event.dataTransfer?.types.includes("Files")) event.preventDefault(); });

// Many pages that edit the same documents at once, over real sockets but without
// a browser. It prints the speed, the waiting and the memory of the server, and
// fails if a page misses an edit or if two pages end with different texts. It is
// not a test of speed, since the numbers depend on the machine. From the root:
//   finch build -p folio --release --bin folio && finch build -p folio --release --bin replays
//   node apps/folio/client/tests/load.mjs
//
// That runs four mixes of documents and pages. To choose one:
//   --docs 8 --pages 5   documents, and pages that have each of them open
//   --edits 400          what each page sends, unless --seconds are over first
//   --gap 200            about how many ms between edits. Without it a page sends
//                        the next edit when the last is saved
// To compare two builds, pass --server path/to/folio, and take turns.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { appendFileSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { isMainThread, parentPort, Worker, workerData } from "node:worker_threads";

const usual = [
  { docs: 1, pages: 40, edits: 50, gap: 0 },
  { docs: 8, pages: 5, edits: 400, gap: 0 },
  { docs: 40, pages: 5, edits: 100, gap: 0 },
  { docs: 40, pages: 5, edits: 30, gap: 200 },
];
const micros = () => Number(process.hrtime.bigint() / 1000n);
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

class Page {
  sent = new Map(); // When each edit was sent, until it is saved.
  have = {}; // The last number seen of each site.
  log = []; // Every operation, in the order this page got them.
  mine = [];
  others = [];
  saved = [];
  seen = [];
  problems = [];
  seq = 0;
  clock = 0;
  last = null;
  live = false;

  constructor(base, doc, name, cookie, { gap = 0, edits = 0, onDone = () => {} } = {}) {
    Object.assign(this, { doc, name, gap, edits, onDone });
    this.ready = new Promise((done) => { this.isReady = done; });
    this.socket = new WebSocket(`${base.replace("http", "ws")}/d/${doc}/socket`, { headers: { cookie } });
    this.socket.onopen = () => this.send({ case: "hello", data: { identity: null, version: { seen: {} }, void: [] } });
    this.socket.onmessage = (event) => this.take(JSON.parse(event.data));
    this.socket.onerror = (event) => { this.problems.push(`socket: ${event.message ?? "error"}`); this.isReady(); };
    this.socket.onclose = ({ code, reason }) => { if (!this.isDone) this.problems.push(`closed by the server: ${code} ${reason}`); this.isReady(); };
  }

  send(message) { this.socket.send(JSON.stringify(message)); }

  take({ case: kind, data }) {
    if (kind === "welcome") {
      const welcome = data._0 ?? data;
      this.site = welcome.identity.site;
      this.note(welcome.operations, false);
      this.isReady();
    } else if (kind === "edit") {
      this.note(data.operations, true);
    } else if (kind === "saved") {
      const now = micros();
      for (const [seq, at] of this.sent) {
        if (seq > data.seq) continue;
        this.saved.push(now - at);
        this.sent.delete(seq);
      }
      if (this.live && !this.gap && !this.sent.size) this.edit();
    } else if (kind === "ruled") {
      this.problems.push(JSON.stringify({ kind, data }).slice(0, 200));
    }
  }

  note(operations, isNews) {
    const now = micros();
    for (const operation of operations) {
      const before = this.have[operation.site] ?? 0;
      if (operation.seq !== before + 1) this.problems.push(`${operation.site} ${operation.seq} came after ${before}`);
      if (operation.void) this.problems.push("an edit was void");
      this.have[operation.site] = operation.seq;
      this.log.push(operation);
      if (operation.change.case !== "insert") continue;
      const { id, text } = operation.change.data;
      this.clock = Math.max(this.clock, id.counter + text.length - 1);
      if (operation.site === this.site) continue;
      this.others.push(id);
      if (this.others.length > 50) this.others.shift();
      // The text is the time at which it was typed.
      if (isNews) this.seen.push(now - parseInt(text, 36));
    }
  }

  // Mostly typing on, now and then after somebody else's words, or a deletion.
  edit() {
    if (this.seq >= this.edits) {
      this.live = false;
      return this.onDone();
    }
    const dice = Math.random();
    let change;
    if (dice < 0.1 && this.mine.length > 20) {
      const [[start, length]] = this.mine.splice(Math.floor(Math.random() * 10), 1);
      change = { case: "delete", data: { spans: [{ start, length }] } };
    } else {
      const text = `${micros().toString(36)} `;
      const id = { counter: this.clock + 1, site: this.site };
      const after = dice > 0.9 && this.others.length ? this.others[Math.floor(Math.random() * this.others.length)] : this.last;
      change = { case: "insert", data: { id, after, text } };
      this.last = { counter: id.counter + text.length - 1, site: this.site };
      this.mine.push([id, text.length]);
    }
    const operation = { site: this.site, seq: ++this.seq, change };
    this.sent.set(operation.seq, micros());
    this.note([operation], false);
    this.send({ case: "edit", data: { operations: [operation] } });
  }

  start() {
    this.live = true;
    if (!this.gap) return this.edit();
    const tick = () => {
      if (!this.live) return;
      this.edit();
      setTimeout(tick, this.gap * (0.5 + Math.random()));
    };
    setTimeout(tick, Math.random() * this.gap);
  }

  hasAll(expected) { return !this.sent.size && Object.entries(expected).every(([site, seq]) => !seq || this.have[site] === seq); }

  end(folder) {
    this.isDone = true;
    writeFileSync(join(folder, `${this.doc}.${this.name}.json`), JSON.stringify(this.log));
    this.socket.close();
  }
}

// The pages are spread over threads, so that they do not wait for each other.
async function drive({ base, cookie, jobs, mix, folder, done }) {
  const pages = [];
  const onDone = () => Atomics.add(done, 0, 1);
  // A few at a time, since more than 128 new connections at once can overflow
  // the queue in which they wait on macOS.
  while (pages.length < jobs.length) {
    const some = jobs.slice(pages.length, pages.length + 8).map(([doc, name]) => new Page(base, doc, name, cookie, { ...mix, onDone }));
    await Promise.all(some.map((page) => page.ready));
    pages.push(...some);
  }
  parentPort.on("message", async ({ start, stop, expected }) => {
    if (start) for (const page of pages) if (page.site) page.start();
    if (stop) {
      for (const page of pages) page.live = false;
      parentPort.postMessage(pages.map((page) => [page.doc, page.site, page.seq]));
    }
    if (!expected) return;
    const end = Date.now() + 30_000;
    while (!pages.every((page) => page.hasAll(expected[page.doc])) && Date.now() < end) await sleep(20);
    for (const page of pages) {
      if (!page.hasAll(expected[page.doc])) page.problems.push("a page does not have every edit");
      page.end(folder);
    }
    const all = (field) => pages.flatMap((page) => page[field]);
    parentPort.postMessage({ saved: all("saved"), seen: all("seen"), problems: all("problems") });
  });
  parentPort.postMessage("ready");
}

class Server {
  constructor(program, folder, port) {
    Object.assign(this, { program, folder, port, base: `http://127.0.0.1:${port}` });
  }

  static async start(program, folder) {
    const port = await new Promise((done) => {
      const probe = createServer().listen(0, "127.0.0.1", () => {
        const { port } = probe.address();
        probe.close(() => done(port));
      });
    });
    const server = new Server(program, folder, port);
    await server.run();
    return server;
  }

  async run() {
    this.end = null;
    this.process = spawn(this.program, ["--listen", `127.0.0.1:${this.port}`, "--database", join(this.folder, "db.sqlite")]);
    for (const stream of [this.process.stdout, this.process.stderr]) stream.on("data", (data) => appendFileSync(join(this.folder, "server.log"), data));
    this.ended = new Promise((done) => this.process.on("exit", (code, signal) => { this.end = `${code ?? signal}`; done(); }));
    this.process.on("error", (error) => { this.end = error.message; });
    for (let tries = 0; tries < 200; tries++) {
      if (this.end) throw new Error(`the server ended: ${this.end}`);
      if (await fetch(`${this.base}/login`).then((reply) => reply.ok, () => false)) return;
      await sleep(50);
    }
    throw new Error("the server does not answer");
  }

  async stop() {
    this.process.kill("SIGTERM");
    await this.ended;
  }

  usage() {
    const [size, time] = execFileSync("ps", ["-o", "rss=,time=", "-p", this.process.pid]).toString().trim().split(/\s+/);
    return { megabytes: size / 1024, seconds: time.split(":").reduce((sum, part) => sum * 60 + Number(part), 0) };
  }

  async post(path, body, cookie) {
    const headers = { "content-type": "application/json", origin: this.base, ...(cookie && { cookie }) };
    const reply = await fetch(this.base + path, { method: "POST", headers, body: JSON.stringify(body) });
    if (!reply.ok) throw new Error(`${path}: ${await reply.text()}`);
    return reply;
  }
}

const spread = (times) => {
  const sorted = Float64Array.from(times).sort();
  const at = (part) => (sorted.length ? (sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * part))] / 1000).toFixed(1) : "-");
  return `median ${at(0.5)}, 95% ${at(0.95)}, 99% ${at(0.99)}, longest ${at(1)} ms`;
};

async function measure(options, mix, folder) {
  const server = await Server.start(options.server, folder);
  try {
    const signedUp = await server.post("/api/signup", { name: "loader", display: "Loader", password: "correct horse battery" });
    const cookie = signedUp.headers.get("set-cookie").split(";")[0];
    const docs = [];
    for (let n = 0; n < mix.docs; n++) docs.push((await (await server.post("/api/documents", { title: `Doc ${n}` }, cookie)).json()).id);

    const jobs = docs.flatMap((doc) => Array.from({ length: mix.pages }, (_, n) => [doc, n]));
    const threads = Math.min(6, jobs.length);
    const done = new Int32Array(new SharedArrayBuffer(4));
    const shared = { base: server.base, cookie, mix, folder, done };
    const workers = Array.from({ length: threads }, (_, i) => new Worker(new URL(import.meta.url), { workerData: { ...shared, jobs: jobs.filter((_, j) => j % threads === i) } }));
    const answers = () => Promise.all(workers.map((worker) => new Promise((answer, fail) => { worker.once("message", answer); worker.once("error", fail); })));
    const tell = (message) => { for (const worker of workers) worker.postMessage(message); };
    await answers();

    const before = server.usage();
    let peak = before.megabytes;
    const watch = setInterval(() => { if (!server.end) peak = Math.max(peak, server.usage().megabytes); }, 250);
    const began = performance.now();
    tell({ start: true });
    while (performance.now() - began < options.seconds * 1000 && done[0] < jobs.length && !server.end) await sleep(5);
    const stopped = answers();
    tell({ stop: true });
    const counts = (await stopped).flat();
    const took = (performance.now() - began) / 1000;

    const expected = Object.fromEntries(docs.map((doc) => [doc, {}]));
    for (const [doc, site, seq] of counts) expected[doc][site] = seq;
    const finished = answers();
    tell({ expected });
    const results = await finished;
    clearInterval(watch);
    if (server.end) throw new Error(`the server ended: ${server.end}`);
    const cpu = server.usage().seconds - before.seconds;
    await Promise.all(workers.map((worker) => worker.terminate()));

    const all = (field) => results.flatMap((result) => result[field]);
    const problems = all("problems");
    // What a new page is given, now and after the server read its file again.
    const visit = async (name) => {
      for (const doc of docs) {
        const page = new Page(server.base, doc, name, cookie);
        await page.ready;
        if (!page.hasAll(expected[doc])) page.problems.push(`a ${name} page does not have every edit`);
        page.end(folder);
        problems.push(...page.problems);
      }
    };
    await visit("fresh");
    await server.stop();
    await server.run();
    await visit("later");

    const edits = counts.reduce((sum, [, , seq]) => sum + seq, 0);
    console.log(`${mix.docs} documents, ${mix.pages} pages each, ${mix.gap ? `an edit every ${mix.gap} ms` : "as fast as they are saved"}`);
    console.log(`  ${edits} edits, ${(edits / took).toFixed(0)} a second, and ${(all("seen").length / took).toFixed(0)} a second shown to others`);
    console.log(`  saved:   ${spread(all("saved"))}`);
    console.log(`  shown:   ${spread(all("seen"))}`);
    console.log(`  server:  ${before.megabytes.toFixed(0)} MB, at most ${peak.toFixed(0)}, and ${((cpu * 1000) / Math.max(1, edits)).toFixed(2)} ms of CPU time for each edit`);
    assert.ok(edits > 0, "no page could edit");
    assert.deepEqual([...new Set(problems)], []);
  } finally {
    await server.stop();
  }
  execFileSync(options.replays, [folder], { stdio: "inherit" });
}

if (isMainThread) {
  const text = (usual) => ({ type: "string", default: usual });
  const { values } = parseArgs({
    options: {
      server: text("target/release/folio"), replays: text("target/release/replays"), seconds: text("40"),
      docs: { type: "string" }, pages: text("5"), edits: text("100"), gap: text("0"),
    },
  });
  const chosen = { docs: +values.docs, pages: +values.pages, edits: +values.edits, gap: +values.gap };
  for (const mix of values.docs ? [chosen] : usual) {
    const folder = mkdtempSync(join(tmpdir(), "folio-load-"));
    try {
      await measure({ ...values, seconds: +values.seconds }, mix, folder);
      rmSync(folder, { recursive: true });
    } catch (error) {
      process.exitCode = 1;
      console.log(`FAILED  ${error.message}\n  See ${folder}`);
    }
  }
  process.exit();
} else {
  await drive(workerData);
}

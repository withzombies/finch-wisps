// Keeps work safe when the page closes or the connection fails. It listens to
// the document's socket, stores our edits until every server has them, and hands
// over what earlier pages left behind. The next connection may lead to another
// server than the last, which has yet to hear of the newest edits.
//
// Any tab may hand over any edit it finds, even one a live tab is about to
// send. The server ignores an edit it has, and only the page that owns a site
// name ever makes new edits under it, so nothing can be sent twice or
// disagree. That is why this needs no locks between tabs.

const sparesWanted = 3;
// Larger documents are not copied, by the length of their edits as JSON. Their
// unsent edits still are.
const largestCopy = 100_000_000;
// The server waits this long for a hello, and a little more.
const longestFetch = 100_000;
const largestRequest = 1_500_000;
// Pictures added here are kept for a week, and not too many of them. By then
// every server has them, or somebody has noticed.
const pictureDays = 7;
const mostPictures = 100_000_000;
// How long until edits that a server could not place yet are offered again,
// and those that only some servers have.
const [soon, later] = [5000, 30_000];

const post = (path, body) => fetch(path, { method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json" }, body: JSON.stringify(body ?? {}) });

// `tell` takes an event for Elm.
class Device {
  constructor(tell) {
    this.tell = tell;
    this.rows = Rows.open();
    this.visit = null;
    this.order = 0;
    this.channel = globalThis.BroadcastChannel ? new BroadcastChannel("folio") : null;
    if (this.channel) this.channel.onmessage = ({ data }) => this.overheard(data);
  }

  // Storage that fails must never get in the way of editing.
  async attempt(work, otherwise) {
    const rows = await this.rows;
    if (!rows) return otherwise;
    try { return await work(rows); } catch (error) { console.warn("Folio could not use this browser's storage:", error); return otherwise; }
  }

  // --- One document on screen

  enter(document) {
    this.visit = { document, account: null, site: null, own: [], saved: 0, people: {}, early: [], size: 0, heard: [], welcomed: false, recalled: false, copied: null, sites: new Set(), refused: null, broken: false };
  }

  leave() { clearTimeout(this.visit?.handing); this.settle(this.visit); this.visit = null; }

  // Before each attempt to connect: hand over what other pages left. False
  // means the server cannot be reached and it is too early to connect, since
  // our own edits may build on those.
  async prepare() {
    const { visit } = this;
    clearTimeout(visit.handing);
    if (visit.refused) return true;
    const left = await this.attempt(async (rows) => {
      const account = await rows.account();
      return account ? (await rows.edits(account, visit.document)).filter((row) => row.site !== visit.site) : [];
    }, []);
    if (!left.length) return true;
    try {
      const me = await fetch("/api/me");
      if (me.status >= 500) return false;
      if (!me.ok || (await me.json()).id !== left[0].account) return true;
      const saved = {};
      const kept = {};
      for (const part of inRequests(left)) {
        const identities = [...new Map(part.map((row) => [row.site, { site: row.site, key: row.key }])).values()];
        const reply = await post(`/api/documents/${visit.document}/unsent`, { identities, operations: part.map((row) => row.operation) });
        if (reply.status === 401) return true;
        if (reply.status >= 500 || reply.status === 429) return false;
        if (!reply.ok) {
          const lost = left.filter((row) => !(row.seq <= saved[row.site]));
          visit.refused = new Set(lost.map((row) => row.site));
          const reason = await reply.json().then((body) => body.error.reason, () => "");
          await this.surrender(visit, lost, reply.status === 404 ? "you no longer have access to this document" : reason);
          return true;
        }
        const answer = await reply.json();
        Object.assign(saved, answer.saved);
        Object.assign(kept, answer.kept);
      }
      const done = left.filter((row) => row.seq <= kept[row.site]);
      const safe = left.filter((row) => row.seq <= saved[row.site] && !row.saved && !done.includes(row));
      await this.attempt(async (rows) => { await rows.confirm(done); if (safe.length) await rows.note(safe); });
      // Some build on text this server lacks, or another server lacks them.
      if (done.length < left.length && visit === this.visit) this.offerAgain(visit, left.every((row) => row.seq <= saved[row.site]) ? later : soon);
      return true;
    } catch { return false; }
  }

  // What the page starts from, so that the server need only send what is new: the
  // copy that is here, or else the history over HTTP, where it is compressed.
  // Without either everything comes through the socket.
  async begin() {
    const { visit } = this;
    if (visit.welcomed || visit.recalled) return;
    const copy = await this.attempt(async (rows) => {
      const account = await rows.account();
      const about = account && await rows.document(account, visit.document);
      return about?.whole ? { account, operations: await rows.copy(account, visit.document) } : null;
    }, null);
    const operations = copy ? copy.operations : await this.fetched(visit);
    if (visit !== this.visit || visit.welcomed || visit.recalled) return;
    visit.copied = copy?.account ?? null;
    visit.sites = new Set(copy?.operations.map((operation) => operation.site));
    if (!copy) visit.early = operations;
    if (operations.length) this.tell({ beginning: operations });
  }

  async fetched(visit) {
    try {
      const reply = await fetch(`/api/documents/${visit.document}/edits`, { signal: AbortSignal.timeout(longestFetch) });
      if (!reply.ok) return [];
      const text = await reply.text();
      visit.size = text.length;
      return JSON.parse(text);
    } catch { return []; }
  }

  offerAgain(visit, wait) {
    visit.handing = setTimeout(async () => {
      if (visit === this.visit && !await this.prepare() && visit === this.visit) this.offerAgain(visit, later);
    }, wait);
  }

  // Show the person what could not be saved, so that they can copy it.
  async surrender(visit, left, reason) {
    const operations = await this.attempt((rows) => rows.copy(left[0].account, visit.document), []);
    // The page may already have found that the document is gone, and left it.
    if (!this.visit || visit === this.visit) this.tell({ leftover: { reason, operations: latest([...operations, ...left.map((row) => row.operation)]), edits: left.map((row) => row.operation) } });
  }

  // Called with each message from the server.
  heard(text) {
    const { visit } = this;
    if (!visit) return;
    const message = JSON.parse(text);
    if (!visit.welcomed) visit.size += text.length;
    if (message.case === "edit") {
      if (visit.welcomed) this.note(visit, message.data.operations); else visit.early.push(...message.data.operations);
    } else if (message.case === "ruled") {
      this.note(visit, message.data.operations);
    } else if (message.case === "known") {
      Object.assign(visit.people, message.data.people);
      this.note(visit, []);
    } else if (message.case === "arrived") {
      visit.people[message.data.site] = message.data.person;
    } else if (message.case === "saved") {
      visit.saved = Math.max(visit.saved, message.data.seq);
      this.note(visit, []);
    } else if (message.case === "kept") {
      this.confirm(visit, message.data.seq);
      this.note(visit, []);
    } else if (message.case === "welcome") this.welcomed(visit, message.data._0);
    else if (message.case === "access" && visit.account) this.attempt((rows) => rows.describe(visit.account, visit.document, { role: message.data.role }));
  }

  // Every server has our own edits up to `seq`.
  confirm(visit, seq) {
    const done = visit.own.filter((row) => row.seq <= seq);
    visit.own = visit.own.filter((row) => row.seq > seq);
    if (done.length) this.attempt((rows) => rows.confirm(done));
  }

  welcomed(visit, { identity, role, people, version, kept, operations }) {
    const all = visit.early.concat(operations);
    visit.early = [];
    visit.site = identity.site;
    visit.account = people[identity.site].id;
    visit.people = people;
    visit.saved = version.seen[identity.site] ?? 0;
    const { account, document } = visit;
    // A page that comes back is sent only what it lacks.
    // Unless it could not use its copy and got the same from the start again.
    const isUsed = visit.copied === people[identity.site].id && !all.some((operation) => operation.seq === 1 && visit.sites.has(operation.site));
    const returned = visit.welcomed || visit.recalled || isUsed;
    this.attempt(async (rows) => {
      await this.changeAccount(rows, account);
      const about = { account, document, role, people, title: globalThis.document.title, at: Date.now() };
      if (returned) {
        await rows.extend(account, document, all);
        await rows.describe(account, document, { role, people, at: about.at });
        await rows.tidy(account, document);
      } else await rows.replace(about, visit.size < largestCopy ? all : null);
      for (let count = await rows.spares(account); count < sparesWanted; count++) {
        const reply = await post(`/api/documents/${document}/identity`);
        if (!reply.ok) break;
        await rows.addSpare(account, await reply.json());
      }
    });
    this.attempt((rows) => this.offerPictures(rows, account, document));
    visit.welcomed = true;
    this.confirm(visit, kept);
    this.note(visit, []);
  }

  // Other people's edits and a new title, stored a little later.
  note(visit, operations) {
    visit.heard.push(...operations);
    visit.timer ??= setTimeout(() => this.settle(visit), 500);
  }

  settle(visit) {
    if (!visit) return;
    clearTimeout(visit.timer);
    visit.timer = undefined;
    const operations = visit.heard;
    visit.heard = [];
    if (!visit.account) return;
    const safe = visit.own.filter((row) => row.seq <= visit.saved && !row.saved);
    for (const row of safe) row.saved = true;
    this.attempt(async (rows) => {
      if (operations.length) await rows.extend(visit.account, visit.document, operations);
      if (safe.length) await rows.note(safe);
      if (visit === this.visit) await rows.describe(visit.account, visit.document, { title: globalThis.document.title, people: visit.people });
    });
  }

  // The server could not be reached. If that is why, open our own copy.
  async recall() {
    const { visit } = this;
    if (!visit || visit.welcomed || visit.recalled) return;
    if (await fetch("/api/me").then((reply) => reply.status < 500, () => false)) return;
    await this.attempt(async (rows) => {
      const account = await rows.account();
      const about = account && await rows.document(account, visit.document);
      if (!about?.whole || visit !== this.visit || visit.welcomed || visit.recalled) return;
      const operations = await rows.copy(account, visit.document);
      const edits = await rows.edits(account, visit.document);
      this.order = Math.max(this.order, ...edits.map((row) => row.order));
      const identity = about.role.case === "viewer" ? null : await rows.takeSpare(account);
      if (visit !== this.visit || visit.welcomed) return;
      const people = { ...about.people };
      if (identity) people[identity.site] = Object.values(people).find((person) => person.id === account);
      Object.assign(visit, { recalled: true, account, people, site: identity?.site ?? null });
      this.tell({ recalled: { identity, role: about.role, people, title: about.title, operations: latest([...operations, ...edits.map((row) => row.operation)]) } });
    });
  }

  // --- Pictures

  // The editor added this one.
  keepPicture({ hash, blob }) {
    const { visit } = this;
    if (!visit?.account) return;
    const { account, document } = visit;
    this.attempt(async (rows) => {
      await rows.dropPictures(Date.now() - pictureDays * 86_400_000, mostPictures - blob.size);
      await rows.keepPicture({ account, document, hash, blob, size: blob.size, at: Date.now() });
    });
  }

  // The server that took a picture may be lost before it passes the file on, so
  // ask each one we connect to. The page itself may show it from a cache.
  async offerPictures(rows, account, document) {
    for (const { hash, blob } of await rows.pictures(account, document)) {
      const path = `/api/documents/${document}/images`;
      const { status } = await fetch(`${path}/${hash}`, { method: "HEAD", cache: "no-store" });
      if (status === 404 || status === 503) await fetch(path, { method: "POST", headers: { "Content-Type": "application/octet-stream" }, body: blob });
    }
  }

  // --- What Elm asks for

  // Store our own edits. Elm hears when they are safe.
  keep({ identity: { site, key }, operations }, online) {
    const { visit } = this;
    // After a failure there would be a gap, and nothing later could be sent.
    if (!visit?.account || visit.broken) return;
    // First what they build on.
    if (visit.heard.length) this.settle(visit);
    const batch = Math.max(this.order + 1, Date.now());
    const rows = operations.map((operation, index) => {
      this.order = batch + index;
      return { account: visit.account, document: visit.document, site, key, seq: operation.seq, order: this.order, batch, operation };
    });
    visit.own.push(...rows);
    this.attempt((store) => store.keep(rows, !online).then(() => true), false).then((safe) => {
      if (safe) this.tell({ stored: { site, seq: rows[rows.length - 1].seq } }); else visit.broken = true;
    });
  }

  // The page gave up these edits itself. It starts over with the server's copy.
  dropSite(site) {
    const { visit } = this;
    if (!visit?.account) return;
    Object.assign(visit, { own: [], saved: 0, site: null, early: [], size: 0, welcomed: false, recalled: false, copied: null });
    this.attempt((rows) => rows.forgetSite(visit.account, visit.document, site));
  }

  // The person has seen what was refused and does not want it.
  dropLeftovers(document) {
    const sites = this.visit?.refused ?? [];
    this.attempt(async (rows) => {
      const account = await rows.account();
      if (account) for (const site of sites) await rows.forgetSite(account, document, site);
    });
  }

  // The document is not theirs to read any more. Unsent edits stay, because
  // the person has yet to see them.
  dropCopy(document) {
    this.attempt(async (rows) => {
      const account = await rows.account();
      if (account && !(await rows.edits(account, document)).length) await rows.forget(account, document);
    });
  }

  dropDocument(document) {
    this.attempt(async (rows) => { const account = await rows.account(); if (account) await rows.forget(account, document); });
  }

  // Titles of the documents with edits that would be lost by signing out. One
  // that any server has is not lost.
  async unsent() {
    const titles = await this.attempt(async (rows) => {
      const account = await rows.account();
      if (!account) return [];
      const waiting = new Set((await rows.edits(account)).filter((row) => !row.saved).map((row) => row.document));
      const known = new Map((await rows.documents(account)).map((row) => [row.document, row.title]));
      return [...waiting].map((id) => ({ id, title: titleOf(known.get(id)) }));
    }, []);
    this.tell({ unsent: titles });
  }

  // Documents that will open without a connection.
  async library() {
    const kept = await this.attempt(async (rows) => {
      const account = await rows.account();
      return account ? (await rows.documents(account)).filter((row) => row.whole).sort((a, b) => b.at - a.at).map((row) => ({ id: row.document, title: titleOf(row.title) })) : [];
    }, []);
    this.tell({ library: kept });
  }

  // Someone signed in. What is here for others stays out of their sight.
  signedIn(account) { this.attempt((rows) => this.changeAccount(rows, account)); }

  async changeAccount(rows, account) {
    const before = await rows.account();
    if (before === account) return;
    await rows.setAccount(account);
    if (before) await this.clear(rows, before);
  }

  // What someone has not sent waits for them. The rest can go.
  async clear(rows, account) {
    if ((await rows.edits(account)).every((row) => row.saved)) await rows.forget(account);
  }

  async replaced() {
    await this.attempt(async (rows) => { const account = await rows.account(); if (account) await this.clear(rows, account); });
  }

  async signedOut() {
    const account = await this.attempt((rows) => rows.account());
    if (!account) return;
    await this.attempt((rows) => rows.forget(account));
    this.channel?.postMessage({ signedOut: account });
  }

  overheard({ signedOut }) {
    if (!signedOut || this.visit?.account !== signedOut) return;
    this.visit = null;
    location.replace("/login");
  }
}

const titleOf = (title) => (title ?? "").replace(/, Folio$/, "") || "Untitled";

// Edits made in one go stay in one request, since the server takes proposed
// text only together with the mark that calls it so.
const inRequests = (rows) => {
  const parts = [[]];
  let size = 0;
  rows.forEach((row, index) => {
    if (size > largestRequest && row.batch !== rows[index - 1].batch) { parts.push([]); size = 0; }
    parts[parts.length - 1].push(row);
    size += JSON.stringify(row.operation).length;
  });
  return parts;
};

globalThis.FolioDevice = Device;

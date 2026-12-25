// What Folio keeps in the browser, in IndexedDB. Everything belongs to an
// account, so that people who share a computer never see each other's work.
//
//   edits      our own edits that some server may lack, by account, document,
//              site and number. `order` puts them after all they build on, and
//              `saved` is set once any server has them.
//   copies     operations of documents opened here, for reading them offline
//   documents  the role, title and people of each of those
//   spares     site names nobody has used yet, for editing without a connection
//   pictures   those added here lately, in case the only server that has one is
//              lost before it has passed it on
//   about      which account was here last
//
// No password or session is ever stored. An edit carries the key of its site,
// which the server accepts only from the account it was made for.

const asked = (request) => new Promise((done, fail) => { request.onsuccess = () => done(request.result); request.onerror = () => fail(request.error); });

// Each edit once, where it first was. A server may have changed its mind about
// whether one counts, and only what comes from a server says so.
const latest = (operations) => {
  const all = new Map();
  for (const operation of operations) {
    const name = `${operation.site} ${operation.seq}`;
    if ("void" in operation || !all.has(name)) all.set(name, operation);
  }
  return [...all.values()];
};

const mostRows = 100;

class Rows {
  // Resolves with null where the browser will not store anything.
  static open() {
    return new Promise((done) => {
      try {
        const request = indexedDB.open("folio", 2);
        request.onupgradeneeded = ({ oldVersion }) => {
          const db = request.result;
          db.createObjectStore("pictures", { keyPath: ["account", "document", "hash"] });
          if (oldVersion) return;
          db.createObjectStore("edits", { keyPath: ["account", "document", "site", "seq"] });
          db.createObjectStore("documents", { keyPath: ["account", "document"] });
          db.createObjectStore("copies", { autoIncrement: true }).createIndex("place", ["account", "document"]);
          db.createObjectStore("spares", { autoIncrement: true }).createIndex("account", "account");
          db.createObjectStore("about");
        };
        request.onsuccess = () => {
          // Let a newer page change the shape of the database.
          request.result.onversionchange = () => request.result.close();
          done(new Rows(request.result));
        };
        request.onerror = () => done(null);
      } catch { done(null); }
    });
  }

  constructor(db) { this.db = db; }

  // Run `work` in one transaction. Resolves with its result once that is safe.
  change(stores, work, durability = "default") {
    return new Promise((done, fail) => {
      const change = this.db.transaction(stores, "readwrite", { durability });
      let result;
      change.oncomplete = () => done(result);
      change.onabort = () => fail(change.error ?? new Error("the browser could not store this"));
      Promise.resolve(work((name) => change.objectStore(name))).then((value) => { result = value; }, () => { try { change.abort(); } catch {} });
    });
  }

  read(store, work) { return work(this.db.transaction(store).objectStore(store)); }

  static within(...prefix) { return IDBKeyRange.bound(prefix, [...prefix, []]); }

  // --- Edits

  keep(rows, urgent) {
    // Without a connection this is the only copy, so wait for the disk.
    return this.change(["edits"], (store) => { for (const row of rows) store("edits").put(row); }, urgent ? "strict" : "relaxed");
  }

  async edits(account, document) {
    const range = document ? Rows.within(account, document) : Rows.within(account);
    return (await this.read("edits", (store) => asked(store.getAll(range)))).sort((a, b) => a.order - b.order || a.seq - b.seq);
  }

  // Every server has these now, so they are part of the document.
  confirm(rows) {
    if (!rows.length) return Promise.resolve();
    const { account, document } = rows[0];
    return this.change(["edits", "copies"], (store) => {
      for (const { site, seq } of rows) store("edits").delete([account, document, site, seq]);
      store("copies").add({ account, document, operations: rows.map((row) => row.operation) });
    });
  }

  // Some server has these. Others may lack them, so keep them for now.
  note(rows) {
    return this.change(["edits"], async (store) => {
      for (const { account, document, site, seq } of rows) {
        const row = await asked(store("edits").get([account, document, site, seq]));
        if (row) store("edits").put({ ...row, saved: true });
      }
    }, "relaxed");
  }

  forgetSite(account, document, site) {
    return this.change(["edits"], (store) => { store("edits").delete(Rows.within(account, document, site)); });
  }

  // --- Copies of documents

  // Replace the copy with what the server just sent, all of it.
  async replace(about, operations) {
    const place = [about.account, about.document];
    await this.change(["copies", "documents"], async (store) => {
      const old = await asked(store("copies").index("place").getAllKeys(place));
      for (const key of old) store("copies").delete(key);
      if (operations) store("copies").add({ account: about.account, document: about.document, operations });
      store("documents").put({ ...about, whole: !!operations });
    });
  }

  extend(account, document, operations) {
    return this.change(["copies"], (store) => { store("copies").add({ account, document, operations }); }, "relaxed");
  }

  describe(account, document, more) {
    return this.change(["documents"], async (store) => {
      const row = await asked(store("documents").get([account, document]));
      if (row) store("documents").put({ ...row, ...more });
    });
  }

  document(account, document) { return this.read("documents", (store) => asked(store.get([account, document]))); }

  documents(account) { return this.read("documents", (store) => asked(store.getAll(Rows.within(account)))); }

  async copy(account, document) {
    const rows = await this.read("copies", (store) => asked(store.index("place").getAll([account, document])));
    return latest(rows.flatMap((row) => row.operations));
  }

  // Everything that arrives adds a row. Many small ones are slow to read.
  tidy(account, document) {
    return this.change(["copies"], async (store) => {
      const place = store("copies").index("place");
      const keys = await asked(place.getAllKeys([account, document]));
      if (keys.length <= mostRows) return;
      const rows = await asked(place.getAll([account, document]));
      for (const key of keys) store("copies").delete(key);
      store("copies").add({ account, document, operations: latest(rows.flatMap((row) => row.operations)) });
    });
  }

  // --- Pictures

  keepPicture(row) { return this.change(["pictures"], (store) => { store("pictures").put(row); }); }

  pictures(account, document) { return this.read("pictures", (store) => asked(store.getAll(Rows.within(account, document)))); }

  // Drop what was kept before a moment, and then the oldest until `room` is enough.
  dropPictures(before, room) {
    return this.change(["pictures"], async (store) => {
      const rows = (await asked(store("pictures").getAll())).sort((a, b) => b.at - a.at);
      let size = 0;
      for (const row of rows) {
        size += row.size;
        if (row.at < before || size > room) store("pictures").delete([row.account, row.document, row.hash]);
      }
    });
  }

  // --- Site names

  spares(account) { return this.read("spares", (store) => asked(store.index("account").count(account))); }

  addSpare(account, identity) { return this.change(["spares"], (store) => { store("spares").add({ account, identity }); }); }

  // Each is given out once, to one tab. A transaction settles who gets it, and
  // a name that has been used is never used by another page again.
  takeSpare(account) {
    return this.change(["spares"], async (store) => {
      const key = await asked(store("spares").index("account").getKey(account));
      if (key === undefined) return null;
      const { identity } = await asked(store("spares").get(key));
      store("spares").delete(key);
      return identity;
    }, "strict");
  }

  // --- Accounts

  account() { return this.read("about", (store) => asked(store.get("account"))); }

  setAccount(account) { return this.change(["about"], (store) => { store("about").put(account, "account"); }); }

  // Remove one document, or everything the account has here.
  async forget(account, document) {
    const prefix = document ? [account, document] : [account];
    await this.change(["edits", "documents", "copies", "spares", "pictures", "about"], async (store) => {
      store("edits").delete(Rows.within(...prefix));
      store("pictures").delete(Rows.within(...prefix));
      store("documents").delete(document ? prefix : Rows.within(...prefix));
      const places = document ? IDBKeyRange.only(prefix) : Rows.within(account);
      for (const key of await asked(store("copies").index("place").getAllKeys(places))) store("copies").delete(key);
      if (document) return;
      for (const key of await asked(store("spares").index("account").getAllKeys(account))) store("spares").delete(key);
      if (await asked(store("about").get("account")) === account) store("about").delete("account");
    });
  }
}

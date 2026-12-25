# RFC 0001: Opening long documents

**Status:** Proposed on 25 December 2026. Nothing is built.

*Today* means `253d29f`, with Finch `a480bbb0`. Every number was measured on one Mac (M5 Max) with server and Chrome on it, unless it says otherwise. The changes were tried in a copy outside the repository.

## Summary

Opening a document takes longer the more it was edited: 1.6 s after 100,000 edits and 11.7 s after 400,000. The plan was a snapshot of the text on the server. **Measuring showed that this is the smallest part.** Most of the time goes into sending every edit to the page again and applying them there. So this proposes four steps, most useful first:

1. The page applies a long history once, not once for each part.
2. The page starts from the copy it already keeps, and asks only for what is new.
3. A page without a copy gets the history compressed.
4. The server keeps old edits packed, for the first visit after a restart.

A snapshot of the text is not among them. The reasons are under "Alternatives".

## Motivation

The time until everything is there and one can type:

| | 100,000 edits | 400,000 edits |
| --- | ---: | ---: |
| First visit after the server started | 1.5 to 1.6 s | 11.7 s |
| Another browser, a moment later | 1.0 s | 9.4 s |
| **The same browser again** | **0.95 s** | **8.9 s** |
| Sent each time | 20 MB | 81 MB |

An edit is about one letter, so 100,000 edits are a text of some 84,000 characters here. The history is that of `bench`: five pages in turns, 40 letters at a time.

**The third row is the usual one, and the least necessary.** The browser has all of these edits in its own copy, for working offline, and downloads them again. On this Mac the 20 MB cost little. At 50 Mbit/s they take 3.2 s more, by calculation.

### Where the time goes

On the server, in milliseconds:

| Step | 100,000 | 400,000 |
| --- | ---: | ---: |
| Read the rows and decode their JSON | 350 | 1,400 |
| Work out which edits count | 38 | 154 |
| Build the text | 71 | 310 |
| Everything else | 85 | 350 |
| **Opened** | **550** | **2,220** |

A server never closes a document that it has opened, so this happens once for each document after a restart. On the page it happens at every visit.

On the page, 400,000 edits arrive in 76 messages of up to 2 MB. For each, `Text.apply` lays out the whole document again (`Loom.from`), so the time grows with the square of the length. The same edits in one go take a fraction of it.

## What changes

### 1. Collect the parts

Until the `welcome`, the page keeps the edits it gets and does not draw them. Then it applies all of them together.

| | 100,000 | 400,000 |
| --- | ---: | ---: |
| First visit | 1.55 → 1.2 s | 11.7 → 4.9 s |
| Another browser | 1.0 → 0.6 s | 9.4 → 2.6 s |

A page then shows nothing until all is there. Today the beginning of a long history shows after 0.2 to 0.8 s, but nobody can type into it. A line "Opening…" with a number replaces it.

This also belongs here: `inParts` copies the rest of the history for each part, in the turn of the `Document`, so everyone who is writing waits. With `slice` it takes 300 instead of 550 ms at 400,000. Step 2 avoids it for most visits.

### 2. Start from the browser's copy

`device.js` can do this already, but only when the server cannot be reached (`recall`). The page would always read its copy, and then say hello with the version it has. The server sends the rest, as it does to a page that lost its connection.

| The same browser again | 100,000 | 400,000 |
| --- | ---: | ---: |
| Time | 0.95 → 0.5 s | 8.9 → 1.9 s |
| Sent | 20 MB → 1 kB | 81 MB → 1 kB |

Rules:

- **Nothing of the copy is shown before the server answers.** Otherwise somebody who lost access would see the document once more. If the server cannot be reached, everything stays as it is today. With 4403 the copy is deleted.
- **The page takes no spare identity.** Those are for working offline. The `welcome` brings one. The prototype did take one, so this part is not tried yet.
- **Verdicts that changed meanwhile arrive as they do now.** The hello names the void edits that the page knows, and the server answers with those it judges otherwise (`disputed`).
- **A copy that cannot be read counts as none.** The page then asks for everything.

The limit for copies needs a repair. `largestCopy` is 30 MB, but as the code reads, only the last message is compared with it. So today a document of any length is copied, and the browser may throw the storage away when it is full. See question 2.

### 3. Compress the history

The 20 MB are JSON that repeats itself: gzip makes 1.35 MB of them in 24 ms, or 0.96 MB in 69 ms. The socket of Finch has no compression.

So a page without a copy fetches the history over HTTP first, from `GET /api/documents/{id}/edits`, through `doors.reader`. `delivery.Compress` and the browser do the rest. The page treats the answer as its copy and goes on with step 2, so there is one way to begin and not two. Edits that arrive in between come with the `welcome`.

A short document comes with the `welcome` as today. If what a page lacks does not fit into one message, the server answers the hello with "fetch it first" instead, and the page says hello again afterwards. See question 3.

I did not try this step. The sizes and the times of gzip are measured, the rest is not.

### 4. Pack old edits on the server

A row holds one edit as about 200 bytes of JSON. Packed, 16,384 edits together, it is 15 bytes. The format is numbers of variable length, each id as the distance from the last one, and each name once.

| | 100,000 | 400,000 |
| --- | ---: | ---: |
| Reading the log | 350 → 27 ms | 1,400 → 108 ms |
| Opening the document | 550 → 210 ms | 2,220 → 880 ms |
| Size beside the database | 1.5 MB of 46 | 6.3 MB of about 185 |

```sql
CREATE TABLE packs (
    document TEXT NOT NULL,
    until INTEGER NOT NULL,     -- the last `position` in it
    format INTEGER NOT NULL,
    names TEXT NOT NULL,
    body BLOB NOT NULL,
    PRIMARY KEY (document, until)
) WITHOUT ROWID
```

**The rows stay, and they alone are the truth.** Servers exchange them by stamp. A pack is a faster copy and can be deleted at any time.

- **What is new** is found by `position`, through the index that is there. That takes 2 to 15 ms. An index by stamp would be faster to read, but it made saving 5 to 6% slower (3,830 instead of 4,051 edits a second on the M1).
- **An edit that arrives late from another server** has a new `position` and an old stamp. It is outside the packs, and `merged` puts it in its place.
- **An edit that is replaced** by an earlier one of the same number (`keepEdit`) deletes the packs of its document, in the same transaction. This is rare: two servers must have accepted the same edit.
- **Verdicts are not in a pack.** They depend on changes of access that may still arrive. Working them out takes 38 ms.
- **Packs are made after a document was opened**, if 16,384 edits or more are loose. The rows are read outside the server's turn to write. `Journal` counts replaced edits, and if the count has changed when the pack is saved, it is thrown away.
- **An unknown `format`** is ignored, so an older program can open the database of a newer one.

The first visit is then about 0.35 s shorter at 100,000 edits (measured) and about 1.3 s at 400,000 (from the table).

## Drawbacks

- Step 1 shows the beginning of a long document later than today.
- Step 2 makes the browser's copy matter every day, and not only offline. A mistake in it would show at once. That is a risk, and also the reason that it would be found.
- Step 4 is a second form of the log. A mistake there could show a wrong document on one server. The tests below compare both forms, and deleting the table repairs it.

## Alternatives

**A snapshot of the text on the server.** It is small, 200 kB at 100,000 edits, and is read in 6 ms. But the server needs the log as well: for new pages, for judging suggestions, for versions and for exports. So the snapshot saves only what step 4 leaves, some 135 of 210 ms, once after each restart. It also holds verdicts. A late edit or a late change of access makes it wrong, and then it has to be built anew. Steps 1 and 2 would still be needed for the page.

**Send a snapshot of the text to the page.** It would be the smallest download. But the page also works from the edits: its copy, and which of them count. It could not work offline with a snapshot alone, and the merge rules would need a third form in two languages. If step 3 is not enough one day, this is what comes next.

**Drop old edits.** Loro calls this a shallow snapshot. An edit from a page or server that was away since before the cut can then not be taken in. Folio promises that it can.

**One JSON for many edits, instead of a format of our own.** Decoding 100,000 edits from one text takes 194 ms, and from packs 19.

**Compression of sockets in Finch** (RFC 7692). Every program would gain, also for short messages. It costs memory for each connection, and I found no clear answer on how browsers and other servers handle that. It is worth a proposal of its own there. Step 3 does not wait for it.

## Prior art

- **[Yjs](https://github.com/yjs/y-leveldb)** stores each update by itself and can merge them into one, which is step 4 without the rows.
- **[Automerge](https://automerge.org/docs/under-the-hood/storage)** keeps small pieces and packed ones side by side. Whoever packs deletes only pieces that they have read. We delete nothing.
- **[Loro](https://loro.dev/blog/v1.0)** made loading ten times faster with a new format, by its own measurements, and offers the shallow snapshot above.
- **Figma** loads the last checkpoint and then the journal after it, [according to others](https://s2.dev/blog/durable-yjs-rooms). It has one server for each file, so nothing arrives late.

## Verification

- `bench --open` also times reading from packs, and a new `opening.mjs` times the four rows above in Chrome.
- **Step 1:** the browser scenarios, and one with a history of several parts.
- **Step 2:** a browser scenario for each rule: new edits while away, a verdict that changed, access lost, an edit made offline, a copy that cannot be read. After each, the page's text equals the server's.
- **Step 3:** edits that arrive between the history and the hello, and the new route in `access.finch`.
- **Step 4:** random histories read from packs and from rows are equal, with late and replaced edits. The simulated cluster packs at random moments and runs with a few hundred seeds.

## Plan

| Step | Size | Alone useful |
| --- | --- | --- |
| 1. Collect the parts, and `slice` in `inParts` | Small | Yes |
| 2. Start from the copy | Medium, in the client | Yes |
| 3. History over HTTP | Small, after 2 | Yes |
| 4. Packs | Medium, in `storage` | Yes |

I recommend 1 and 2 now, 3 right after, and 4 when restarts are seen to hurt.

## Questions

1. **Which steps?** *Recommended:* 1, 2 and 3. Step 4 waits.
2. **How large may a copy be?** *Recommended:* 100 MB for one document, counted over all parts, and the documents that were opened longest ago go first. Browsers differ in what they allow, so this has to be checked before it is built.
3. **Who decides that a history is fetched over HTTP?** *Recommended:* the server, in its answer to the hello, since only it knows how much the page lacks. The other way is that a page without a copy always asks over HTTP first. That needs no new message, but costs every short document a round trip.

## Later

**A server that never closes a document needs more and more memory.** With one document of 100,000 edits open in two pages it had 330 to 350 MB, and with one of 400,000 between 1.0 and 1.8 GB, 46 MB before. Closing documents that nobody has open would solve this, and it would make opening from the store common. Step 4 is then worth it, and the two belong together.

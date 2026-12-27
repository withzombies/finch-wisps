# RFC 0021: Send it again, and it is still done once

**Status:** Accepted on 27 December 2026 with the recommended answers, and **implemented** the same day. How to use it is in the [README of `wisp_once`](../../wisp_once/README.md). *Today* means `ecb2848` with Finch `50c65d78`. Code marked `ignore` shows the proposal.

**Built differently:**

- **No limit of 64 KB.** `wisp_orm` makes `LONGTEXT` on MySQL, so the reason for it was wrong.
- **`Key.given` was not needed.** For a form, `Key.of` takes the random value and what was typed. With a comparison instead, somebody who goes back, changes the bird and sends again would have got a 422, and in a form with files the change would have been lost without a word.
- `Key.sent` leaves out what follows the type in `Content-Type`, since a boundary differs in each attempt.
- `Void` is neither `Encode` nor `Decode`, so work without a result answers with `true`.
- MySQL cannot limit the wait for a lock in one statement. The limit is set for the connection and put back, also after a deadlock, and a test asks every connection of the pool.
- The starter uses it for its form.

## Summary

A client that got no answer has to send its request again. That should be harmless, however often it happens. `traffic.Idempotency` cannot promise it, because it remembers in the memory of one server what was done in a database. This proposes a crate `wisp_once` on top of `wisp_orm`, which **saves the key and the result in the same transaction as the work**. Either both are there or neither is. `traffic.Idempotency` goes away.

```finch,ignore
let order = orders.run(db, wisp_once.Key.sent(req, by: me.id)?) { tx in
    Order(buyer: me.id, bird: wanted).insert(tx).orAbort()
}?
return wisp.json(order, status: 201)
```

A repeat does not run the block. It gets the `order` of the first time.

## Motivation

`Idempotency` is right as long as the first request ended, the server still runs and the repeat reaches the same one. Otherwise:

| What happened | A repeat today |
| --- | --- |
| The database was lost during `COMMIT` | Is refused with 409, even if nothing was saved. Somebody has to look |
| The request was cut off just after it had saved, by `Timeout` or because the client left | **Does it twice** |
| The server was started again | **Does it twice** |
| The repeat reaches another server | **Does it twice** |
| The key was pushed out by newer replies (64 MiB) | **Does it twice** |

These are the moments in which clients repeat. No better memory helps, since memory and database can always disagree about the last moment.

The same need is met by hand elsewhere: `webhooks.finch` tells its readers to save the id of a message in a unique column, in the same transaction as what the message causes. A job of `wisp_queue` can run twice too.

## Guide-level explanation

### In a handler

```finch,ignore
let orders = wisp_once.Once.new("orders")          // made once, when the program starts

func order(_ req: wisp.Request) -> wisp.Reply {
    let me = req.user()?
    let wanted: Wanted = req.json()?
    let order = orders.run(db, wisp_once.Key.sent(req, by: me.id)?) { tx in
        let made = Order(buyer: me.id, bird: wanted.bird).insert(tx).orAbort()?
        _ = queue.push(tx, .receipt(order: made.id)).orAbort()?
        return .ok(made)
    }?
    return wisp.json(order, status: 201)
}
```

- **The client makes the key** when somebody presses the button, not when it sends. It keeps the key until it has an answer, so every attempt has the same one. A UUID is right.
- **Do all the work with `tx`.** Whoever uses `db` inside the block by mistake gets an error, and nothing is saved.
- **If the block answers with an error, nothing happened** and the key is free. "Sold out" can become "bought" later.
- **The block may run more than once** before one run is saved. So do not send mail in it. Push a job with `tx`.
- **`by:` is whose key it is.** Nobody gets the result of somebody else by guessing a key.

What a client sees:

| | Answer |
| --- | --- |
| It was done before | The result of the first time |
| It was not done | It is done now |
| It is being done at this moment | 409 with `Retry-After: 1` |
| The same key with another request | 422 |
| No key, or one that is no key | 400 |

The first three need no thought: **send again until there is an answer.** 409 has two meanings then, since "sold out" is one as well, so ours carries `Retry-After`.

### Messages of other services, and jobs

```finch,ignore
let news = hooks.check(req)?
billing.run(db, wisp_once.Key.of([news.id.orNotFound("id")?])) { tx in book(tx, news.body) }?

// In a job, which wisp_queue may run a second time after a server died:
ledger.run(db, wisp_once.Key.of(["invoice", f"{invoice}"])) { tx in book(tx, invoice) }
```

### Forms

A page puts a new key into the form with `html.hidden("once", key)`, and the handler reads it with `Key.given(text, by: me.id, for: req)`. A second press of the button then gets the page of the first.

### Calling another service

A payment cannot be part of our transaction. Save the order and push a job, and let the job call the service **with a key made from our row**, such as `order-<id>`. Stripe takes one, for example. If a service does not, no library can make that call safe.

## Reference-level explanation

```finch,ignore
pub struct Once { … }
impl Once {
    pub static func new(_ name: String) -> Once           // keys of two names never meet
    pub func keeping(_ time: time.Duration) -> Once       // a week unless told otherwise
    pub func withClock<C: datetime.Clock>(_ clock: C) -> Once
    pub func run<DB: sql.SqlExecutor, R: Encode & Decode>(
        _ db: DB, _ key: Key, _ work: (DB) -> Result<R, wisp.Abort>
    ) -> Result<R, wisp.Abort>
}
impl Key {
    pub static func sent(_ req: wisp.Request, by: String) -> Result<Key, wisp.Abort>                  // the header
    pub static func given(_ text: String, by: String, for: wisp.Request) -> Result<Key, wisp.Abort>
    pub static func of(_ parts: [String]) -> Key
}
pub func migrations() -> [wisp_orm.Migration]
pub func sweep<DB: sql.SqlExecutor>(_ db: DB) -> Result<Int, sql.SqlError>    // once an hour
```

The table `wisp_once` has `id` (SHA-256 of name, `by` and key, as the primary key), `print`, `result` (JSON) and `expires_at`. `print` is a SHA-256 of method, address, content type and body, as in `Idempotency`. `Key.of` has none.

### The steps

1. Look for the row, outside a transaction. If it is there, the work was done: compare `print` and answer with `result`.
2. Begin a transaction, always the outermost, and **insert the row**. If another request has the key, the database makes this wait until that one ends.
3. If there was a row after all, go to 1.
4. Run `work`, write its result into the row and commit.
5. If only the `COMMIT` failed so that it may have been done (`.mayBeStored`), begin again at 1. The same after a deadlock in step 2. At most five times, then the client gets an error and may send again.

**The insert decides, never the look.** After a lost connection the database may still be busy with the old `COMMIT`. Whoever looks then sees nothing and does the work twice. Whoever inserts waits for it.

**Step 5 is only for an error of the transaction itself.** `run` sees those apart from the errors of `work`, which it passes on. So `Abort.maybeDone()` is no longer needed.

### Waiting has an end

A server that loses power leaves its transaction open, and the database notices late. Until then the key is taken. In the prototype, repeats then waited in MySQL up to 50 seconds each and held a connection all that time. So:

- Step 2 waits one second at most (`lock_timeout`, `innodb_lock_wait_timeout`), and what was set before comes back before `work` runs. Then the answer is 409.
- Within one server, a second request with a key in use gets its 409 at once, without a connection.
- The README tells how to let the database end such transactions: `idle_in_transaction_session_timeout` on PostgreSQL, `wait_timeout` on MySQL. Without it, a key can stay taken for hours. It is never done twice.

SQLite has one writer. There the wait is the usual `busy_timeout`.

### What is kept

- **The result, not the reply.** The handler makes the reply each time, so cookies and headers are fresh, and the same type works in a job. Guards run again as well: whoever lost access gets no old result.
- **At most 64 KB**, as `TEXT` of MySQL holds. A larger result is an error and undoes the work, so it shows in the first test. Answer with an id and read the rest.
- **As plain text.** Put no secret into it.
- If a new version of the program cannot read an old result, a repeat gets a 409 that says it was done. Give new fields a default.
- After the row is swept, a repeat is a new request. The time must be longer than anybody repeats. Stripe keeps keys for at least 24 hours.

### Cost

Microseconds for one small insert, one after another, best of five rounds of 1,500:

| | SQLite | PostgreSQL | MySQL |
| --- | --- | --- | --- |
| A transaction without it | 30 | 751 | 1,047 |
| With it | 74 | 1,851 | 2,848 |
| A repeat | 15 | 230 | 227 |

These are five more statements: the look, two for the limit on waiting, the insert and the result. M5 Max with a load of about 10, databases in containers, so read them as proportions.

### `Idempotency` goes away

Ryan asked on 27 December 2026 that it is either repaired or removed. **It cannot be repaired.** What only one process remembers is gone after a restart and unknown to other servers. If it saved its replies in the database, but not in the transaction of the work, a crash between the two would still leave the question open. If it saved them in that transaction, it would be `Once`.

It is also the more tempting of the two: one line in front of all routes, and it works in every test. No program here uses it.

- `idempotency.finch`, its tests and `recent_map.finch`, which nothing else needs, are deleted: 474 lines. So are `Abort.maybeDone()` and `isMaybeDone`, which only it reads. A lost `COMMIT` stays a 500.
- **A program without a database** has nothing here that could be done twice, unless it calls another service. Then it passes the client's key on to that service.
- A small program uses `Once` with SQLite, in the file it has anyway.
- It goes in the same step in which `Once` comes, so that there is always one of them.

## Drawbacks

- **A handler has to take part.** Nothing notices a route that forgot. A layer cannot do it, see below.
- The work is one transaction. Long work holds its locks for as long.
- One line in front of all routes is no longer enough. It never was.
- It covers one database. Servers that keep apart, as those of folio do, need ids that the client makes. Folio's edits have them already.

## Rationale and alternatives

- **Keep `Idempotency` beside it, with a warning.** The first version of this text said so. Then there are two tools for one need, and the one that is easier to use is wrong in the moments that count.
- **Do nothing.** Today's 409 is honest, but it hands the question to a person, and the other four rows do it twice without a word.
- **A store in the database for the middleware**, saved before and after the handler. Survives a restart, but it is a second transaction. If the server dies between the two, nobody knows whether the work was done.
- **A layer that opens the transaction** and hands `tx` on in the request. Then a handler that uses its own `db` is not covered, and nothing says so. With `run`, that is an error. A transaction would also be open while the body is read and the page is drawn.
- **A mark "being done" in a transaction of its own.** Repeats would not wait in the database. But after a crash the mark stays, and somebody has to guess when it is stale.
- **A unique column in the program's own table.** Good, and enough where the row is the result. It says nothing about work with several tables, and each handler has to read the first result back itself.
- **Steps that go on where they stopped**, as `acidic_job` has them. Needed when one request calls several services. Jobs do that here.

## Prior art

| | What it does | What it teaches |
| --- | --- | --- |
| **[Stripe](https://docs.stripe.com/api/idempotent_requests)** | Saves status and body once the work began, also of a 500. Compares parameters. Keeps keys for at least 24 hours | A saved 500 makes repeats safe but useless. Its newer API repeats failed work. We forget what failed, since nothing of it is left |
| **[Brandur Leach](https://brandur.org/http-transactions)** | One request, one transaction, tried again inside after a conflict | The same idea. Jobs belong into the transaction too |
| **[The same, with keys](https://brandur.org/idempotency-keys)** | Steps with "recovery points" around calls to others, and a key for them made from our own row | The rule for payments above. Suggests keeping keys for about 72 hours, so that a bug of a Friday can be repaired |
| **[`acidic_job`](https://github.com/fractaledmind/acidic_job)** for Rails | Jobs in steps. A step and its mark share a transaction only if asked | Ours has no weaker way to choose |
| **[Stripe's webhooks](https://docs.stripe.com/webhooks)** | May send an event more than once, and says to log the ids | `Key.of` |
| **[The draft of the IETF](https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-09.html)**, version 9 of November 2026 | 400 without a key, 409 while the first runs, 422 for another request | We follow all three. It wants the key in quotation marks. We take the header as it is, as `Idempotency` does today |

## Verification

- The storm of the prototype becomes a test: many senders, time limits, work that fails after it wrote, and connections cut around `COMMIT`. Each operation is there exactly once, and every answer is its own.
- A transaction that stays open holds a key: repeats get a 409 after about a second, and other keys go on.
- Every row of the table for clients. A result that is too large leaves nothing behind.
- The same key under two names and of two people. A program whose result has a new field.
- A whole flow in `tests/flows.finch`: an order, a form pressed twice, a webhook and a job.

## Plan

1. `Once`, `Key.sent`, `Key.of`, the table and `sweep`, with the storm on three databases. `Idempotency`, `RecentMap` and `maybeDone` go in the same change.
2. `Key.given`, and the flows. The documentation of `webhooks.finch` points here.
3. The starter of `wisp_cli` uses it if it has a form that makes something.

## Unresolved questions

1. **Keep the result or the whole reply?** Recommended: the result, for the reasons above. The price is that a repeat after a release can look different from the first answer.
2. **How long, unless told otherwise?** Recommended: a week. Services repeat messages for days, and a row is small.
3. **Should a repeat wait for the first, instead of a 409?** Recommended: no. The draft asks for 409, and those who wait hold connections.
4. **The name.** `wisp_once` is short and says it. But `wisp_queue` has `once` as well, for "only one waiting".

## What was checked

- **Run, with a prototype of about 60 lines on `wisp_orm`:** operations sent by three senders at once, a third of the attempts with a limit of 1 to 12 ms, and one in ten failing after it wrote. For PostgreSQL 17 and MySQL 8.4 a proxy cut connections before, during and after `COMMIT`. In four longer runs on each and one shorter one, 13,000 operations were sent about 63,000 times: none was done twice, none was missing and no answer was wrong. SQLite, without cuts of the connection, had 4,500 operations. The same storm without the key did every operation several times.
- **Run:** the same with clients that vanish and leave their transaction open, 100 operations on each of the two, with the databases told to end those after three seconds. The wait without an end showed itself here.
- **Run:** the wrong handle inside the block, which is an error on all three. The costs.
- **Read, not run:** the five rows under Motivation, in the code of `Idempotency`. The draft directly, the other pages through a tool that sums them up.
- **Not tried:** `Once` and `Key` as they are written here, the 409 (the prototype answered 503 after the wait), the check within one server, several programs at once, a failover to another database, results near 64 KB, Linux.

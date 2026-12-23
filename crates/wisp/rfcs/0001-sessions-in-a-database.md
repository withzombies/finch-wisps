# RFC 0001: Sessions in a database

**Status:** Implemented in December 2026. The [README of `wisp_sessions`](../../wisp_sessions/README.md) describes how it is. *Today* means `4ab1e50`, before it. Two things came out otherwise than first proposed: each row has a UUID as its id, and the user is found by a hash. The table below says why.

## Summary

`auth.Sessions` can only keep sessions in memory. Every restart signs everybody out, and two servers cannot share them. This proposes:

1. **A crate `wisp_sessions`** with a `SessionStore` on `wisp_orm`, so on SQLite, PostgreSQL and MySQL.
2. **A change to the trait `SessionStore`.** `save` replaces all data of a session, so two requests at once can lose what one of them wrote. `change` takes a function instead, and the store makes sure that nothing is lost.

```finch,ignore
let sessions = auth.Sessions.new(wisp_sessions.DatabaseSessions.new(db))
```

It does not belong in the standard library, because it is about cookies and signing in.

## Motivation

**A restart signs everybody out.** `MemorySessionStore` says so in its documentation and suggests writing your own store. Everyone who deploys has to.

**Several servers do not work.** A visitor who signs in on one server is a stranger on the next.

**A value can get lost.** `Sessions.put` reads the session, adds to its data and saves all of it. I let two requests of one browser each put a different value at the same time, 200 times with the store in memory. A value was lost 3 times. With a database, the time between reading and saving is longer, so it would happen more often. The documentation admits it: "When two requests write at once, the later one wins". But the two did not write the same thing.

`folio` is not affected. Its sessions are facts that its servers exchange, and it would not use this.

## Guide-level explanation

Add the table to your migrations, and give the store to `Sessions`:

```finch,ignore
pub func migrator() -> wisp_orm.Migrator {
    wisp_orm.Migrator.new([sightings(), wisp_queue.migration(), wisp_sessions.migration()])
}

let store = wisp_sessions.DatabaseSessions.new(db)
let sessions = auth.Sessions.new(store).lasting(idleSeconds: 7_200, lifetimeSeconds: 604_800)
```

Nothing else changes. `signIn`, `signOut`, `put` and `signOutEverywhere` do what they did, and `signOutEverywhere` now reaches every server at once.

Sessions that ended stay in the table until somebody deletes them. They are never answered, so this is only about space. Do it once an hour, for example with the timetable of `wisp_queue`:

```finch,ignore
timetable.add("sessions", .hourly(minute: 20), .sweepSessions)
// and in the performer:
case .sweepSessions => store.sweep().map { _ in () }
```

The table holds a hash of what is in the cookie, so nobody can sign in with a stolen copy of it. **The data is readable**, though. Keep ids there and no secrets.

## Reference-level explanation

### The trait

```finch,ignore
pub trait SessionStore: Send {
    // create, load, touch, delete and deleteAll stay as they are.

    /// Replace the data of an existing session by what `edit` makes of it. No
    /// other change may come between. `edit` can be called more than once, so it
    /// must only compute. Answers whether the session existed.
    func change(
        _ key: String, _ edit: ([String: String]) -> Result<[String: String], wisp.Abort>
    ) -> Result<Bool, wisp.Abort>
}
```

`save` goes away. `edit` can refuse, which is where `Sessions` checks the greatest size, now against the data that is really there. When two requests put the same name, the later one still wins.

### The table

| Column | Type | |
| --- | --- | --- |
| `id` | `string(36)` | A UUID that grows with time (version 7), the primary key. It names a session without giving away anything that lets somebody in |
| `token` | `string(64)` | SHA-256 of the cookie's value, unique. The secret stays 32 random bytes, since a UUID has at most 122 random bits |
| `user_id` | `text`, may be null | |
| `owner` | `string(64)`, may be null | SHA-256 of `user_id`, indexed, for `deleteAll`. MySQL compares text without regard to capitals, so `deleteAll` for `wren` ended the sessions of `Wren` too |
| `data` | `text` | JSON, at most 16 KiB as today |
| `revision` | `integer` | Goes up with each change of `data` |
| `created_at`, `expires_at` | `integer` | Seconds. `expires_at` is indexed, for `sweep` |

### What each operation sends

| Operation | Statements |
| --- | --- |
| `load`, on every request with a cookie | 1, by the unique index, with `expires_at > now` |
| `touch` | 1. `Sessions` calls it at most once in a tenth of the idle time, so every 12 minutes by default |
| `create`, `delete`, `deleteAll` | 1 |
| `change` | 2: read, then `UPDATE … WHERE token = ? AND revision = ?`. Again if another change came between |
| `sweep` | 1, `DELETE … WHERE expires_at <= now` |

`change` needs no transaction and no lock, and works the same on all three databases. In each round one of the writers succeeds, so it always ends. Neither `change` nor `touch` ever inserts, so a slow request cannot bring back a session that was signed out.

**If the database cannot be reached**, the answer is 503. It must not be "nobody is signed in", or an outage would show people the sign-in page.

**Clocks.** Servers compare `expires_at` with their own clock, so a clock that is five minutes off moves the end by five minutes.

### Cost

From a prototype with 100,000 sessions in SQLite on an Apple M5 Max, one run:

| | |
| --- | --- |
| `load`, one at a time | 45 µs |
| `load`, 8 at once | 195 µs each |
| 20 changes of one session at once | all 20 kept, 197 rounds |
| `sweep` of 9,999 sessions | 19 ms |

The 197 rounds show the price of not locking: the work grows with the square of the writers. That is fine for the two or three that one browser sends, and wrong for a counter that everybody shares. Such a thing does not belong in a session.

## Drawbacks

- One query more for each request with a cookie.
- Breaks every `SessionStore` that somebody wrote. Nobody has one but the tests.
- One crate more. A visitor's session can be started by anyone for whom a page calls `put`, and unlike the store in memory, the table does not throw away the oldest. Limit the rate of such routes.

## Rationale and alternatives

- **Do nothing.** Every application writes the same store, and probably with the lost update.
- **Put it in `wisp`.** Then `wisp` needs `wisp_orm`, although each can be used without the other today.
- **Put it in `wisp_orm`.** The same the other way round.
- **All of the session in a signed cookie**, as Rails does by default *(from memory)*. It needs no table. But then a session cannot be ended by the server, and `signOutEverywhere` is a promise of `Sessions`.
- **A cache in front of the table.** Another server would go on accepting a session that was signed out. 45 µs is not worth that.
- **A row for each value.** No lost update without a revision, but `load` reads several rows and moving the data at sign-in gets harder.
- **Lock the session for the whole request**, as Laravel can. It makes the requests of one browser wait for each other.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Laravel** | [Requests of one session run at once, and data can get lost](https://laravel.com/docs/12.x/session) when two of them write. `block()` on a route prevents it with a lock | It is a known problem, and left to those who notice it. Better solved in the store |
| **Django** | [Does not delete expired sessions](https://docs.djangoproject.com/en/5.2/topics/http/sessions/#clearing-the-session-store). `clearsessions` should run daily | The same choice as here. It has to be in the first example, or nobody knows |
| **Rails** | [Session ids could be guessed by timing](https://github.com/rails/activerecord-session_store/pull/151) the lookup, until the table held a hash ([CVE-2019-25025](https://nvd.nist.gov/vuln/detail/CVE-2019-25025)) | `Sessions` has always stored a hash. Keep that part out of the store, so that no store can get it wrong |

## Verification

- The tests of `MemorySessionStore` become tests of any store, and run against both, on SQLite, PostgreSQL and MySQL.
- Many `put` at once with different names: every value is there. Leaving out the revision must make it fail.
- A `change` that races with `signOut` leaves no session.
- `wisp_orm.Meter` checks the number of statements in the table above.
- A test signs in, builds a new kernel on the same file, and is still signed in.

## Plan

1. `change` instead of `save`, in the trait, `Sessions` and `MemorySessionStore`. This repairs the lost value by itself.
2. `wisp_sessions` with migration, store and `sweep`.
3. The starter of `wisp new` gets the table and the hourly `sweep`.

## Decided

It is a crate of its own, like `wisp_queue`, and the trait has changed.

## Future possibilities

- Messages that show once, after a redirect. They need nothing more than `change`.
- A list of someone's sessions with browser and place, as many sites show.
- Typed data instead of `[String: String]`.

## What was checked

- **Run:** the lost value, on the current code. The numbers above, with a prototype of all operations on SQLite. `finch test` was not run against it, since it is only a prototype.
- **Read:** `sessions.finch`, `session_store.finch` and the linked pages, some of them only as search results.
- **After it was built:** one test runs against the store in memory and against SQLite, PostgreSQL 17 and MySQL 8.4. The numbers above are still those of the prototype.

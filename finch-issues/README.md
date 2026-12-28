# Problems found in Finch

Found while building this repository. Each has a small program here that shows it. They were first run on 2026-12-21 with finch-lang `38bf0b2`, and again on 2026-12-22 with the toolchain installed since then. **All but 5 and a part each of 8 and 17 are fixed.** 5 is as intended, 10 was added on 2026-12-22, 11 to 17 on 2026-12-23, 18 to 20 on 2026-12-24, 22 on 2026-12-25, and 23 on 2026-12-27. The text below describes each as it was found. Run one with `finchc run <file>`.

| # | Now |
| --- | --- |
| 1 | Fixed. The pool waits for the lock, and answers with an error if it stays locked, instead of keeping a connection without the checks |
| 2 | Fixed |
| 3 | Fixed. All five forms take 1 ms |
| 4 | Fixed |
| 5 | As intended. The error now says to write `Filter.on(...)` |
| 6 | Fixed |
| 7 | Fixed. `wisp_orm` no longer works around it |
| 8 | Fixed for servers on the same machine. Elsewhere TLS is still needed |
| 9 | Fixed |
| 10 | Fixed with `withRows`. One million rows take 99 MB instead of 840, as much as making the table does |
| 11 | Fixed. `wisp_mail` no longer has its own list of months |
| 12 | Fixed |
| 13 | Fixed |
| 14 | Fixed with `JsonError.path()`. `wisp` names the field |
| 15 | Fixed. `Item` in `wisp_input` is a struct |
| 16 | Fixed. A socket asks for 4 MiB, and all 3,000 packets arrive on macOS. `roost` logs dropped packets |
| 17 | Fixed for the program here: 2.9 s one by one, and 3.2 to 3.4 s at once. `roost` spreads its connections since finch-lang `35024243`, but `wisp_rtc` keeps its workaround for slow machines. See the end of 17 |
| 18 | Fixed. The test fails and shows the error |
| 19 | Fixed. The row of the task that succeeded was there in 24 of 24 runs |
| 20 | Fixed. A Rust path may still leave a package of your own, but a fetched library with such a path is refused, and so is publishing one (tried with finch-lang `cd8e5eee`) |
| 21 | Fixed. `wisp_orm` no longer works around it |
| 22 | Fixed. A statement takes 11 us beside other tasks, as alone, and `folio` saves about 30% more edits a second. See the end of 22 |
| 23 | Fixed. The test of the router in `wisp` no longer works around it |

| # | Problem | Kind | Shown by |
| --- | --- | --- | --- |
| 1 | A SQLite pool connection can silently stop checking foreign keys | Bug, can damage data | `sqlite-pool-pragmas.finch` |
| 2 | `finch test <filter>` fails to compile valid tests | Bug | `test-filter/` |
| 3 | Some updates of a class field copy the whole collection | Performance | `class-field-copies.finch` |
| 4 | `Self.method()` is refused in a trait's default method | Bug or missing feature | `self-static-call.finch` |
| 5 | `.name(...)` does not find a static function | Missing feature | `dot-static-func.finch` |
| 6 | A `match` used as a statement needs arms of one type | Surprise | `match-statement-arms.finch` |
| 7 | MySQL text columns arrive as bytes | Bug | `mysql-text-is-bytes.finch` |
| 8 | MySQL logins need TLS until the server knows the password | Missing feature | steps below |
| 10 | A query result cannot be read row by row | Missing feature | `streaming-queries.finch` |
| 11 | Months have no names, and dates of mail and HTTP headers cannot be written or read | Missing feature | `mail-dates.finch` |
| 12 | Calling a method on a field whose struct has no fields does not build | Bug | `empty-struct-field.finch` |
| 13 | SQLite answers with old column names after another connection changed the table | Bug, wrong values without an error | `sqlite-stale-columns.finch` |
| 14 | A JSON value of the wrong type is an error that does not say where it was | Missing feature | `json-wrong-type-names-the-type.finch` |
| 15 | A closure may be given a class, but not a struct that holds one | Bug | `closure-refuses-a-struct-with-a-class.finch` |
| 16 | A UDP socket cannot ask for a larger receive buffer | Missing feature | `udp-receive-buffer.finch` |
| 17 | Tasks that are started one by one mostly share one thread for ever | Performance | `tasks-stay-on-one-thread.finch` |
| 18 | A test that returns an error counts as passed | Bug, hides failures | `test-returning-an-error-passes.finch` |
| 19 | Two savepoints at once in one SQLite transaction lose a row that was reported as saved | Bug, wrong data without an error | `savepoints-of-two-tasks.finch` |
| 20 | Dependencies and Rust parts: two packages with `[rust.native]` do not link, a Rust path may leave the package, `version` and `features` mean nothing, and a changed Rust part compiles all Finch code again | Three bugs, one slow build | `rust-parts/` |
| 21 | SQLite answers a second `BEGIN` with `.syntax`, not `.transaction` | Bug, small | `sqlite-second-begin.finch` |
| 22 | Every small write to SQLite changes threads twice while its worker has other tasks | Performance | `sqlite-writes-change-threads.finch` |
| 23 | The number of a round of `draw.steps` cannot be used in a closure for another task | Bug | `drawn-steps-in-sent-closure.finch` |

## 1. A SQLite pool connection can silently stop checking foreign keys

`SqlitePool.openOne` in `stdlib/sqlite/pool.finch` runs this as one batch and ignores the result:

```finch,ignore
let _ = db.execBatch("PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000; PRAGMA foreign_keys=ON;")
```

If another connection holds a lock at that moment, the first statement fails because there is no busy timeout yet. The other two never run. The pool keeps the connection, which from then on:

- accepts rows that break a foreign key,
- answers "database is locked" at once instead of waiting 5 seconds.

Expected from the program: both halves print the same. Actual:

```text
locked while opening: false
  busy_timeout = 5000
  foreign_keys = 1
  a nest of a bird that does not exist: refused
locked while opening: true
  busy_timeout = 0
  foreign_keys = 0
  a nest of a bird that does not exist: accepted
```

It happens without a deliberate lock too. With six pools opening one new file at the same time, 40 times over, 164 of 240 connections ended up without both settings.

**Suggested fix:** set `busy_timeout` first, on its own, then the others, and return the error if one fails. The read-only branch below it ignores its result as well. A pool on `:memory:` never turns foreign keys on, so a test in memory can pass where a file would refuse. That deserves the same setting, or a sentence in the guide.

**Here:** `Migrator` in `wisp_orm` tries again while the database is locked. That does not bring back the foreign key checks of the pool's connections, so only a fix in Finch solves this.

## 2. `finch test <filter>` fails to compile valid tests

When the filter leaves out a test that has a `///` comment, the comment stays behind with nothing after it.

```sh
cd test-filter
finch test          # 2 passed
finch test isOne    # error[E0100]: expected declaration, found end of file
```

**Suggested fix:** remove a test's doc comment together with the test.

**Here:** run the affected packages, `wisp` and `wisp_crdt`, without a filter.

## 3. Some updates of a class field copy the whole collection

20,000 updates of a field of a class:

| Update | Time |
| --- | --- |
| `self.items = self.items.appending(x)` | 1 ms |
| `self.map[key] = x` | 2 ms |
| `self.items = self.items.appending(contentsOf: [x])` | 584 ms |
| `self.items = self.items.replacing(at: i, with: x)` | 1,393 ms |
| `self.map = self.map.inserting(x, forKey: key)` | 6,571 ms |

The first two change the collection in place. The others look the same to a reader, but their time grows with the size of the collection for each update.

**Suggested fix:** give the last three the same treatment, or a lint that points to the fast form.

**Here:** use the first two forms in hot code.

## 4. `Self.method()` is refused in a trait's default method

```finch,ignore
trait Model {
    static func table() -> String
    static func label() -> String { "table " + Self.table() }   // error[E0359]: expected a value, found a type
}
```

`Self` works there as a type argument, so this does the same and is accepted (`self-static-call-works.finch`):

```finch,ignore
    static func label() -> String { labelOf<Self>() }
```

**Here:** the defaults of `wisp_orm.Model` go through generic functions.

## 5. `.name(...)` does not find a static function

Where the type is known, `.equals("id", 1)` finds a case of an enum, but `.on("id", 1)` does not find a static function that returns the same type. The error is `E0352: type Filter has no case .on`. Swift accepts both.

**Here:** callers write `Filter.on(...)` in full.

## 6. A `match` used as a statement needs arms of one type

An arm that ends in a call returning a value and an arm that ends in an `if` without `else` give `E0371: type mismatch in match arm`, though nobody uses the result.

**Here:** discard the values with `_ =`, or end each arm with the same value.

## 7. MySQL text columns arrive as bytes

`TEXT` and `LONGTEXT` values come back as `.blob`, so `row.text("name")` fails and a decoded `String` field does too. Found with MySQL 8.4.13:

```text
VARCHAR: String
TEXT: [UInt8]
LONGTEXT: [UInt8]
JSON: String
BLOB: [UInt8]
```

MySQL sends the same type code for `TEXT` and `BLOB` and tells them apart by the column's character set, which is 63 for bytes. `stdlib/mysql/packets.finch` reads the character set of a column and drops it (`let _ = r.readU16LE() // charset`).

**Suggested fix:** keep it, and answer with `.text` when it is not 63.

**Here:** `wisp_orm` takes bytes that are valid UTF-8 for text.

## 8. MySQL logins need TLS until the server knows the password

After MySQL starts, the first login of each user fails with `caching_sha2_password full auth requires TLS`. It works once any other client has logged in as that user. To see it:

```sh
docker run -d --name wisp-my -e MYSQL_ROOT_PASSWORD=wisp -e MYSQL_DATABASE=wisp -p 127.0.0.1:53306:3306 mysql:8.4
finchc run mysql-text-is-bytes.finch      # refused
docker exec wisp-my mysql -h127.0.0.1 -uroot -pwisp -e 'select 1'
finchc run mysql-text-is-bytes.finch      # works
```

Refusing to send a password in the clear is right. MySQL also offers to encrypt it with the server's RSA key, which the driver does not support.

**Here:** the notes in `crates/wisp_orm/tests/databases.finch` include that extra login.

## 9. A package with `{ workspace = true }` cannot be used from outside its workspace

`workspace-dependency/lib` is a workspace in which `b` depends on `a` with `{ workspace = true }`. It checks there. `workspace-dependency/app` is a separate package that depends on `b` by path, and fails:

```text
error: dependency `a` in `b` specifies `workspace = true`, but no enclosing `[workspace]` manifest was found
```

The manifest that encloses `b` is one folder above it. Finch seems to look only around the package being built.

**Suggested fix:** look from the folder of the dependency, as Cargo does.

**Here:** packages in `crates/` name each other by path. Only `apps/` and the starter use `workspace = true`.

## 10. A query result cannot be read row by row

`query` collects every row on all three databases. One million rows from a SQLite file of 111 MB take 819 MB of memory. `streaming-queries.md` says what we need.

**Here:** `each` of `wisp_orm` reads in batches by key.

## 11. Months have no names, and dates of mail and HTTP headers cannot be written or read

`Weekday` has `shortName()`, but a month is only a number, so every program that writes a date for people brings its own list. `Instant` writes and reads RFC 3339 and nothing else. Two other forms are fixed by standards and always in English:

- Mail, RFC 5322: `Wed, 23 Dec 2026 04:28:04 +0000`
- HTTP, RFC 9110: `Wed, 23 Dec 2026 04:28:04 GMT`, for `Date`, `Last-Modified`, `Expires` and `If-Modified-Since`

What would do, with names that are only a proposal:

- `Month` as an enum like `Weekday`, with `shortName()` and `name()`, and `date.monthOfYear()` to get it. `Weekday` lacks the long `name()` as well.
- `instant.toRfc5322()` and `instant.toHttpDate()`, with `parseRfc5322` and `parseHttpDate`. A server has to read what a browser sends in `If-Modified-Since`, and should ignore a date it cannot read, so parsing answers with a `Result`.

A general pattern such as `format("EEE, dd MMM yyyy")` is not needed for this, and names in other languages are another matter.

**Fixed** in finch-lang `c09f71a7`, with `toRfc5322`, `toHttpDate` and a way to read each.

## 12. Calling a method on a field whose struct has no fields does not build

`finchc check` accepts the program, and `finchc run` ends with:

```text
error: code generation failed: invalid MIR in `go$Crew$d746`: no place for Field(0) in Struct(StructId(0))
```

`Crew` has a field `mailer` of the type `struct Mailer {}`, and a method of `Crew` calls `self.mailer.greet("a")`. With one field in `Mailer` it builds.

**Suggested fix:** the generated code should allow a struct without fields in that place.

**Here:** nothing depends on it. It came up while trying the examples of a README.

## 13. SQLite answers with old column names after another connection changed the table

One connection drops the column `old` of `t`. The first `SELECT *` of another one then answers:

```text
["id", "old", "name"] [SqlValue.int(1), SqlValue.text("Wren"), SqlValue.nullValue]
name: ok(SqlValue.nullValue)
["id", "name"] [SqlValue.int(1), SqlValue.text("Wren")]
```

The values are right, but stand under the names from before, and `get("name")` is null without an error. The second time everything is right. In a pool, this can happen to any connection after a migration. `sqlite_rt.rs` asks for the number and names of the columns before the first `sqlite3_step`, and that call prepares the statement again when the table has changed.

**Suggested fix:** ask for the number and names of the columns after the first `sqlite3_step`.

**Here:** `wisp_orm` names every column that it reads, so it is not affected. `Sql<Row>` is, if its text has a `*`.

## 14. A JSON value of the wrong type is an error that does not say where it was

`missingKey("name")` names the key. `invalidValue` names the type that was expected, as the guide says, so a wrong `age` and a wrong `address.zip` give the same error:

```text
err(JsonError.invalidValue("Int"))
err(JsonError.invalidValue("Int"))
```

Whoever sent the JSON cannot be told which field to correct. `missingKey` has a smaller form of this: it gives the last name only, so `city` of `address` cannot be told from another `city`.

**Suggested fix:** keep the path to the value, as serde does with `serde_path_to_error` and Swift does with `codingPath`. For example, `JsonError` could have a `path()` that answers `["address", "zip"]`.

**Here:** `wisp` took the type for a field name and answered with `"field": "Int"`. It now says what was expected, without a field. `crates/wisp/rfcs/0003-validation.md` proposes how `wisp` should read forms and JSON.

## 15. A closure may be given a class, but not a struct that holds one

```finch
func withClass(_ box: Box, _ body: (Box) -> Int) -> Int { body(box) }                        // fine
func withStruct(_ box: Box, _ body: (Holder) -> Int) -> Int { body(Holder(box: box)) }       // E0421
```

`closure-refuses-a-struct-with-a-class.finch` shows both. The second one is refused with "cannot share value with unknown closure environment across tasks", though neither call leaves the task. The closure has the plain type `(Holder) -> Int`, without `& Send`.

**Suggested fix:** treat both alike.

**Here:** `Item` in `wisp_input` is a class for this reason alone. As a struct it could not be passed to the closure of `Fields.list`.

## 16. A UDP socket cannot ask for a larger receive buffer

While a program is busy, packets wait in the socket's buffer. Once it is full, the system throws the rest away without telling anybody. `io.UdpSocket` has no way to set its size (`SO_RCVBUF`).

`udp-receive-buffer.finch` sends 3,000 packets of 1,200 bytes to a socket on the same machine and only then reads. In three runs each:

| System | Default size | Packets that arrived |
| --- | --- | --- |
| Linux | 212,992 bytes, up to 16 MB if asked for | 92, 92, 92 |
| macOS | 786,896 bytes | 638, 831, 638 |

**Suggested fix:** let `bind` take the size of the receive buffer, and perhaps of the send buffer. Offer a way to read the size that the system really gave, since Linux silently gives less when `net.core.rmem_max` is lower.

**Here:** `wisp_rtc` receives the sound and pictures of all calls on one socket. No trouble has been traced to this yet, and calls with 50 people ran well.

## 17. Tasks that are started one by one mostly share one thread for ever

A task stays on the thread where it first ran. When a loop waits for work and starts a task for each piece, as every server does with its connections, the loop's own thread is usually the first that is free, so it gets nearly all of them. The others have nothing to do, and can take no task that has begun.

`tasks-stay-on-one-thread.finch` lets 50 tasks calculate at the same time. On an idle Mac mini (M1, 8 processors), in two runs each:

| Started | Time |
| --- | --- |
| All at once | 3.9 and 5.2 s |
| One by one, 2 ms apart | 8.1 and 7.2 s |

**Suggested fix:** give a new task to the thread with the fewest tasks, or let a task that waits move to another thread. A way to ask for the number of processors would help as well.

**Here:** in a call with 50 people, `roost` had one thread 70% busy and four idle. Now and then that thread was full, packets piled up, and the call did not recover. `wisp_rtc` now starts one task for each processor at the same moment and deals out the connections among them (`admitAll` in `calls.finch`). The busiest thread is then at 25%.

**With finch-lang `926ab48e`** and without the workaround, in calls with 50 people on the same Mac mini, the busiest thread was at 61, 67, 40 and 64%, and at 27 and 30% with it. With the server on the four slow cores (`taskpolicy -b`), two threads were at 81 to 100% while others were below 50%. The reason was the HTTP server, which starts 1,088 tasks that wait for visitors, and all tasks counted the same.

**With finch-lang `35024243`** a task that waits hardly counts any more. The busiest thread is then at 25 to 29% without the workaround, as with it. On the slow cores the workaround is still better, so it stays.

## 18. A test that returns an error counts as passed

A `@Test` may return a `Result`, and `?` in it then compiles. If it returns `.err`, the runner drops the value. Both tests of `test-returning-an-error-passes.finch` end with an error, the second before it reaches its `#expect`. With finch-lang `2704fca6`:

```text
tests passed:
2
```

**Suggested fix:** let the test fail and show the error, or refuse a test that returns anything.

**Here:** no test returns a `Result`, so none is wrong. It was found while trying out a test browser, where `?` would make tests shorter.

## 19. Two savepoints at once in one SQLite transaction lose a row that was reported as saved

`SqliteDb.withSavepoint` does not keep other tasks off the connection. If two tasks of one transaction use it at the same time, the savepoints overlap, and rolling back one undoes the other. `savepoints-of-two-tasks.finch` prints this with finch-lang `2704fca6` in 10 runs of 12:

```text
what the blocks answered: [err(SqlError.closed), ok(2)]
what is left: ok([])
```

The row of the task that succeeded is gone. In the other two runs `ok([1])` was left, which is the row of the task that failed. It depends on which task begins first. A statement through the outer connection inside a savepoint that fails also answers `.ok` and is lost.

**Suggested fix:** [RFC 0004 of `wisp_orm`](../crates/wisp_orm/rfcs/0004-transactions-and-errors.md) proposes blocks inside blocks in place of `withSavepoint`, where the inner one has the connection to itself.

**Here:** nothing uses `withSavepoint`.

## 20. Dependencies and Rust parts

Four small programs, with the command, the expected and the actual output of each, are in [`rust-parts/README.md`](rust-parts/README.md). All four were run with finch-lang `2704fca6` on macOS arm64.

**Here:** only `wisp_rtc` has a Rust part, so nothing is blocked. It matters as soon as somebody uses two such packages from elsewhere.

## 21. A second transaction on SQLite is a syntax error

`SqlExecutor.beginTransaction` says that a connection which already has a transaction returns `.transaction`. PostgreSQL and MySQL do. SQLite, run with finch-lang `6ca47d3d`:

```text
one connection: err(SqlError.syntax("cannot start a transaction within a transaction (SQLite error 1)"))
```

A pool does the same. So a function that begins a transaction only if there is none has to look for English words.

**Suggested fix:** SQLite's `beginTransaction` asks `inTransaction()` first, as the other drivers do.

**Here:** `together` in `wisp_orm` took both answers until this was fixed.

## 22. Every small write to SQLite changes threads twice

Since finch-lang `9d4f3d1d`, a statement that writes runs on a thread of its own if its worker has other tasks, so that a slow one does not hold them up. A server always has other tasks, and most of its writes take microseconds. `sqlite-writes-change-threads.finch` prints this with finch-lang `2b3af194`:

```text
round 1: 7 us for each statement alone, 11 us beside 100 tasks that wait
```

`folio` writes one edit with several statements in one transaction, and only one transaction at a time may run. So the switches make everybody wait. Edits a second of `load.mjs`, the median of 6 runs in turns on an M1 with nothing else to do:

| | 8 documents, 5 pages each | 40 documents, 5 pages each |
| --- | --- | --- |
| `folio` and Finch of 2026-12-22 (`2459896`, `f9e504a3`) | 4,191 | 4,255 |
| Now (`79e8d29`, `2b3af194`) | 3,907 | 3,981 |
| Now, but `sqlite_place::run` always stays on the worker | 4,794 | 4,954 |

The runs of one row differ by less than 3%, and those of different rows never overlap.

**Suggested fix:** the reason for the move is good, so not simply without it. Perhaps a whole transaction could stay on the other thread, which makes it two switches instead of two for each statement. Or only a connection whose writes have been slow lately moves. Neither was tried.

**Fixed in `956f866b`:** short writes in a transaction stay on their thread. The same `folio` (`bd9000d`) built with both, on the same M1, the median of 6 runs in turns:

| | 8 documents, 5 pages each | 40 documents, 5 pages each |
| --- | --- | --- |
| Finch `a480bbb0` | 4,036 | 3,955 |
| Finch `956f866b` | 5,512 | 5,353 |

**Use `48ec8901` or later.** In `956f866b` and the versions from 24 December on, a `COMMIT` on a slow disk could answer with an error although it was stored. Since the repair a commit changes threads again, so that a slow disk holds nobody up. Measured in the same way against `956f866b`, that takes 5% with 8 documents (5,532 to 5,250) and 4% with 40 (5,345 to 5,132).

**Here:** nothing worked around it.

## 23. The round of `draw.steps` in a closure for another task

`for index in draw.steps(upTo: 3)` gives an `Int`, but a closure that is `& Send` and calls another closure with `index` in it is refused: `E0421: cannot share value with unknown closure environment across tasks`. The error stands at the name of the test and not at the closure. An ordinary range is accepted. Seen with finch-lang `e9ca2c32`. Run it with `finchc test`. It has nothing to do with `Draw`: any function that loops over something from its own parameter was refused.

**Fixed in `faff64f5`.**

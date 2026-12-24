# RFC 0005: Migrations while people are working

**Status:** Implemented on 24 December 2026, accepted as a whole with the recommended answers. How to use it is in the README under [While people work](../README.md#while-people-work). *Today* means Wisps `90d5b11`, with the Finch installed on 24 December 2026, SQLite 3.54, PostgreSQL 17 and MySQL 8.4. Examples marked `ignore` show the proposed syntax.

**Built differently, after more tests:**

- **On MySQL the limit for locks also holds for an index that is built online.** While it waited behind an open transaction, a read of one row took 2.9 s. PostgreSQL alone holds up nobody there, so only it waits without a limit.
- **The remark on a new reference is about its index.** An optional column with a reference took PostgreSQL 1 ms on 3 million rows, since there is nothing to check. The index that comes with it reads them all, while nobody can read the table. So `indexed: false` ends the remark. On MySQL it stands in any case.
- `waitingForLocks` takes a `time.Duration`.
- A new table takes an index with directions through `indexed(by:)`.
- The tests break the connection in the middle of a build instead of killing the program. The database sees the same. They are in `tests/online.finch`, with 200,000 rows.

## Summary

A migration can stop a running site in three ways. It can wait for a lock while everybody else queues behind it. It can hold a lock while it reads a long table. And it can remove something that servers of the last version still use. This proposes four small things:

1. **A migration gives way.** It waits 5 seconds for a lock, lets the others through and tries again. This is on from the start.
2. **`Migration.online` holds one step that runs outside a transaction**, so an index can be built while people write:

   ```finch,ignore
   Migration.online("2027_01_10_by_place", .addIndex("sightings", Index.on(["place", "id"]).descending(["id"])))
   ```

3. **`migrate:sql` prints only what is waiting**, with a remark above each step that is known to hurt. Nothing has to be confirmed.
4. **A page in the README** on changing a column over several releases, and on moving data in batches with the `each` that exists.

Everything else stays SQL, or waits until somebody needs it: conditions on indexes, checks, changes to a column and SQLite's rebuild.

**It is not very urgent.** The four migrations that exist only create tables, and roost and the starter use SQLite, where most of this cannot happen. Step 1 of the [plan](#plan) is worth doing now. The rest should be ready before the first program on PostgreSQL has a table with a million rows.

## Motivation

Each of these was run, on an M5 Max with the databases in containers and in memory. The machine was busy, so only the sizes count.

**One waiting migration stops everybody.** A report had been reading `birds` for a second. A migration wanted to add a column, which takes a moment but needs the table to itself. It waited for the report, and a plain `SELECT` of one row waited behind the migration: **4.6 s**, until the report was done. PostgreSQL has [no limit by default](https://www.postgresql.org/docs/17/runtime-config-client.html). MySQL's `lock_wait_timeout` was 31,536,000 seconds, a year.

**An index stops all writes.** On PostgreSQL, one update waited 3.7 s for an ordinary index on 5 million rows. With `CONCURRENTLY` it took 0.17 s, including the start of `psql`. But a migration cannot say that, because each one runs in a transaction ([migrations.finch:223](../src/migrations.finch#L223)):

```text
CREATE INDEX CONCURRENTLY cannot run inside a transaction block (SQLSTATE 25001)
```

**`references` on a new column is worse.** `addColumn` makes the index in the same transaction, so on PostgreSQL even readers wait until it is built. With a million rows that was 0.1 s, since all values were null. MySQL checks the key by [copying the table](https://dev.mysql.com/doc/refman/8.4/en/innodb-online-ddl-operations.html), and a write waited 0.7 s.

**SQLite's rebuild deletes rows and says `ok`.** SQLite's [recipe](https://www.sqlite.org/lang_altertable.html) for larger changes is to turn foreign keys off, copy the table and drop the old one. In a migration, `.run("PRAGMA foreign_keys = OFF", [])` does nothing, since that is not possible inside a transaction. The other steps then worked, and this is what came of it:

```text
ok(["rebuild"])       and of three rows in `answers`, which pointed at `rooms` with `cascade`, none was left
```

Roost has exactly these two tables with `cascade` ([store.finch:42](../../../apps/roost/src/storage/store.finch#L42)).

**`migrate:sql` prints every migration there ever was** ([builtins.finch:52](../../wisp_cli/src/builtins.finch#L52)), so nobody can read what the next `migrate` will do. And **an index has no direction**, although our README tells users of `part` to make one "in the same directions".

## Guide-level explanation

### Build an index while people write

`Migration.online` is shown above. It has one step, and that is `.addIndex`, `.dropIndex` or `.run`. Anything else does not compile. Use it for a table that has many rows and is in use. For a new table, put the index into `Table`.

If it fails, for instance because two rows have the same value in a unique index, nothing is recorded and nothing is left behind. Repair the rows and run `migrate` again.

Your own SQL goes in the same way: `Migration.online("…", .run("ALTER TABLE birds VALIDATE CONSTRAINT heavy", []))`. **It must be harmless to run it twice**, because the program can stop after the statement and before the note that it was done.

### Read before you run

```text
-- 7_risky
-- careful: nobody can write to birds until the index is built. Migration.online avoids that
CREATE INDEX "birds_flock_index" ON "birds" ("flock");
-- careful: servers of the last version still ask for birds.place
ALTER TABLE "birds" RENAME COLUMN "place" TO "spot";
-- 8_online
CREATE INDEX CONCURRENTLY "birds_name_index" ON "birds" ("name");
```

This is what the prototype printed, shortened. Remarks appear only here. `migrate` does not repeat them, and there is nothing to switch off.

### Change a column while two versions run

During a release, old and new servers use one database. Each of our queries names its columns, so a new column that is optional or has a default disturbs no old server. Removing one does. The rule is: **a migration may remove only what the release before it no longer used.**

| To | Releases |
| --- | --- |
| Add a column | One. The migration first, then the servers |
| Drop a column | Two. The first stops using it. The second drops it |
| Rename a column, or change its type | Three, and a clean-up |

To rename:

1. Add the new column as optional. The program **writes both and reads the old one**. When no older server is left, fill the new column.
2. The program **reads the new one and still writes both**, because servers of release 1 read the old one.
3. The program uses only the new one. The old one must allow null first, or inserts fail.
4. Drop the old column with the next release.

Two do not suffice. We tried every order of five reads and writes by servers of two neighbouring releases. The three steps never showed an old value. Going from 1 to 3 did, and so did "read the new one, or the old one if it is null". So first ask whether the column needs another name at all. If a pause of a minute is allowed, stop the servers and use `.renameColumn`.

### Move data

For a small table, use `.run("UPDATE …", [])` in the migration. For a large one, that would hold every changed row until the end. Write a function and give the program a command for it. This works today:

```finch,ignore
func fillGrams<DB: sql.SqlExecutor>(_ db: DB) -> Result<Void, sql.SqlError> {
    Bird.query().filter(Bird.grams().isMissing()).each(db, size: 1_000) { birds in
        let ids = birds.map { bird in bird.id }
        _ = Bird.query().filter(Bird.id.among(ids)).update(db, [Bird.grams().sql("kilos * 1000")])?
        tasks.sleep(milliseconds: 20)
        return .ok(())
    }
}
```

The pause was not in our run. Each part is a transaction of its own. The filter says what is left, so after a failure it goes on where it stopped: we ended it after 50,000 of 200,000 rows, and the second run did the other 150,000. The migration that then requires a value fails by itself if a row was missed.

## Reference-level explanation

```finch,ignore
pub enum OnlineStep { case addIndex(String, Index), dropIndex(String, Index), run(String, [sql.SqlValue]) }

Migration.online(_ name: String, _ step: OnlineStep, undo: OnlineStep? = nil) -> Migration
Index.on(_ columns: [String]) -> Index
Index.unique(_ columns: [String]) -> Index
index.descending(_ columns: [String]) -> Index
Migrator.waitingForLocks(milliseconds: Int, tries: Int) -> Migrator      // 5_000 and 10 without this
Migrator.sqlOfWaiting(_ db: DB) -> Result<[String], sql.SqlError>        // replaces text(dialect)
```

`Table` also takes an `Index`, for one with directions. The names of existing indexes do not change. One with directions is named by a hash of them, so it can stand beside the plain one. `migrate:undo` takes an online step back online. It is for your own machine and for the minutes after a release. Later, write a new migration that goes forward, since undoing one deletes what people entered meanwhile.

### Giving way

- **PostgreSQL:** `SET LOCAL lock_timeout` in the transaction of the migration, *after* its name was written down. A second server may wait at that name for longer. If the time is over, all of the migration is undone, and it starts again after a pause of the same length.
- **MySQL:** `lock_wait_timeout` for the session, put back afterwards. Only the statement is tried again, since those before it stay.
- **SQLite:** nothing changes. Readers do not wait there, and `patiently` already repeats when the file is locked.
- After the last try, `run` answers with the error of the database and the number of tries.
- **Building or dropping an index online has no limit.** While it waits, it holds up no reader and no writer. With a limit of 1 s, `CREATE INDEX CONCURRENTLY` failed behind an open transaction and left half an index. An online `.run` has the limit and the tries, because we do not know which locks it takes.

In the prototype, with a limit of 1 s and a report of 4 s, single reads waited at most 1 s and the others 0.05 s, on both servers. The migration was made at the third try. Until [RFC 0004](0004-transactions-and-errors.md) gives `.lockTimeout`, the code has to look for `55P03` and `1205` in the text of the error. That RFC never repeats a lock timeout by itself, since a request would only wait longer. A migration is different: it gives way on purpose, so that others get on, and comes back.

### Online steps

| | Index | Recorded |
| --- | --- | --- |
| PostgreSQL | `CREATE INDEX CONCURRENTLY`, `DROP INDEX CONCURRENTLY` | After the step |
| MySQL | `ALGORITHM=INPLACE LOCK=NONE`, so MySQL refuses rather than stops writers | After the step |
| SQLite | The ordinary statement. There is one writer at a time in any case | In the same transaction, as today |

**There is no state "half done" in our table.** The database knows better. Before it builds an index, the migrator looks for it by name:

- It is there and whole: only the note was missing. Write it down.
- It is there and invalid: drop it and build it again.
- The build fails now: drop what is left at once. PostgreSQL says that half a unique index ["continues to enforce its uniqueness constraint"](https://www.postgresql.org/docs/17/sql-createindex.html), so it would refuse people's rows until somebody noticed.
- `IF NOT EXISTS` in raw SQL is not enough, since it is content with an invalid index.

### Several servers at once

Without a transaction, a name in a table protects nothing. So on PostgreSQL the whole run holds an advisory lock, as it holds `GET_LOCK` on MySQL today.

**The lock must be asked for again and again, with `pg_try_advisory_lock`.** A server that waits inside `pg_advisory_lock` has a snapshot, and `CONCURRENTLY` waits for all snapshots. We ran it: `deadlock detected`, and an invalid index. Other tools [met the same](https://github.com/ThomWright/postgres-migrations/issues/36).

The lock belongs to the connection. If the program is killed, PostgreSQL goes on building, and keeps the lock until it is done. We killed one with `kill -9` in the middle. The next run waited 5 s for that, and ended with a whole index and one note.

- The other servers wait as long as the first needs, also on MySQL, where 300 s is the limit today ([migrations.finch:198](../src/migrations.finch#L198)). Nobody knows how long an index takes. So on a large database run `migrate` before the servers start, and not in each of them.
- The name is still written first in an ordinary migration. PgBouncer in transaction mode does not keep advisory locks, and ordinary migrations stay safe there. Online ones need a direct connection.

### What gets a remark

| Step, on a table that is not new in the same list | Where |
| --- | --- |
| `.addIndex` in an ordinary migration | PostgreSQL |
| `.addColumn` with `references` | PostgreSQL, MySQL |
| `.drop`, `.dropColumn`, `.rename`, `.renameColumn` | All |

Nothing else. A remark must be true each time, or people stop reading. `.run` gets none, because we cannot read SQL, and the README says so. We do not look at how many rows there are, since the test database would say something else than the real one.

### SQLite's rebuild

`run` refuses a `.run` that begins with `PRAGMA foreign_keys` on SQLite: "this does nothing inside a migration, and dropping a table would then delete the rows that point at it". This is a guard and no parser.

The rebuild itself is seldom needed now. SQLite 3.53 [learned](https://www.sqlite.org/lang_altertable.html) `ALTER COLUMN … SET NOT NULL` and `DROP NOT NULL`. That and `ADD CONSTRAINT … CHECK` ran in the SQLite that Finch brings. For another type, add a column, copy, drop and rename. That ran inside one migration, and the three rows that pointed at the table stayed.

### What stays SQL

| | Why |
| --- | --- |
| A condition, `CREATE INDEX … WHERE …` | `.run` can do it today. MySQL has none. And our `upsert` cannot use such an index: PostgreSQL answers "there is no unique or exclusion constraint matching". So it would not even serve the queue's `only_one` |
| Checks, and constraints that are validated later | One line on each database |
| `NOT NULL`, types and defaults of a column | MySQL wants the whole definition again. Laravel's `change()` therefore [drops every attribute that is not repeated](https://laravel.com/docs/migrations) |

**For the standard library** there is nothing new. `sql` has `pinned`, and `.lockTimeout` is in RFC 0004. When to repeat a migration, and what is dangerous, is a matter of taste.

## Drawbacks

- There are two sorts of migrations. The remark in `migrate:sql` says when the other one is better.
- A failed deployment is now possible where the old one would have waited: after ten tries, about 100 s.

## Rationale and alternatives

- **Do nothing.** Right for SQLite. On PostgreSQL the first large table forces people to make indexes by hand, and then our table of migrations is wrong.
- **A switch that turns the transaction off for a whole migration**, as in Rails, Django, Ecto and Liquibase. Then three steps can fail after the second, and nobody knows what is done. With one step there is no "after the second".
- **Refuse dangerous steps until confirmed**, as strong_migrations does. It also refuses all raw SQL, so people learn to write the confirmation without thinking. Most programs here use SQLite, where nearly all of it is wrong.
- **A step that runs Finch code.** Steps would no longer be values that can be compared, printed and undone. A function and a command do the same.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Rails** | [`disable_ddl_transaction!`](https://guides.rubyonrails.org/active_record_migrations.html). It is "generally not advised" to move data in migrations | Data belongs in a command |
| **[strong_migrations](https://raw.githubusercontent.com/ankane/strong_migrations/master/README.md)** | Refuses about 25 steps without `safety_assured`. Calls a short lock timeout "extremely important", and recommends 10 s and 3 tries. Removes invalid indexes only if asked | The best list there is. The timeout helps everybody, so ours is on. Its six steps for renaming are the ones above |
| **Django** | [`atomic = False`](https://docs.djangoproject.com/en/stable/howto/writing-migrations/), and [`AddIndexConcurrently`](https://docs.djangoproject.com/en/stable/ref/contrib/postgres/operations/), which needs it. Its rebuild on SQLite is ["slow and occasionally buggy"](https://docs.djangoproject.com/en/stable/topics/migrations/) | Two things that must be said together should be one. Do not hurry to write a rebuild |
| **Laravel** | [`->online()`](https://laravel.com/docs/migrations) on an index. `--isolated` needs a shared cache, and whoever does not get the lock ends with success | The name. But a server must not start before the tables are ready |
| **Ecto** | [Two switches](https://ecto-sql.hexdocs.pm/Ecto.Migration.html), one for the transaction and one for the lock, or `:pg_advisory_lock`. Its guide says to [only create the index](https://raw.githubusercontent.com/fly-apps/safe-ecto-migrations/main/README.md) in such a migration, and to rename the field and not the column, with `source:` | One step for each migration, here by type. An advisory lock from the start |
| **Flyway** | [A setting](https://documentation.red-gate.com/fd/flyway-postgresql-transactional-lock-setting-277579114.html) for another kind of lock, needed for `CONCURRENTLY` | Users should not have to find it |
| **Liquibase** | `runInTransaction="false"`. An error half-way [can leave its table in an invalid state](https://docs.liquibase.com/concepts/changelogs/attributes/run-in-transaction.html) | The reason for one step |
| **GitLab** | [Up to 50 short tries over 40 minutes](https://docs.gitlab.com/development/migration_style_guide/), then once without a limit | Try often and briefly. We leave out the last part, which is the queue again |
| **pgroll** | [Two versions of the schema at once](https://raw.githubusercontent.com/xataio/pgroll/main/README.md), by views and triggers | It makes a rename one step. The price is triggers, views and PostgreSQL only |
| **gh-ost** | Copies the table from MySQL's log, and can pause. [No foreign keys, no triggers](https://raw.githubusercontent.com/github/gh-ost/master/doc/requirements-and-limitations.md) | For sizes that nobody here has |

## Verification

On all three databases:

- A reader holds the table. Other readers wait no longer than the limit, and the migration is made in the end. Without a limit the test must fail.
- Four servers run an ordinary, an online and another ordinary migration behind an open transaction. Each is made once.
- The program is killed during the build, and between the step and the note. The next run ends with a whole index and one note.
- Each remark has a test that shows the harm, or it is taken out.
- If a killed build can ever leave a note without a whole index, online migrations must not be built this way.

## Plan

1. `waitingForLocks`, on from the start. `migrate:sql` prints what is waiting. The guard for `PRAGMA foreign_keys`. The two README sections on columns and data. No new idea to learn, so this can land now.
2. `Index.on`, `unique` and `descending`. Useful on SQLite too.
3. `Migration.online`, with the advisory lock. When a program runs on PostgreSQL, or before.
4. Remarks in `migrate:sql`. They need step 3, because one of them recommends it.

**What waits, and for what:**

| | Until |
| --- | --- |
| A typed change of a column | A package such as `wisp_queue`, which must run on three databases, has to change one. `.run` cannot differ by database, so there SQL is not enough |
| A rebuild for SQLite, with foreign keys off around the transaction and `foreign_key_check` before the end | Somebody has to change a key or a foreign key |
| Conditions on indexes | Somebody needs one online |

## Unresolved questions

1. **Is the limit for locks on without being asked for?** Recommended: yes, 5 s and ten tries. 5 s is a judgement: longer than most requests, and shorter than people wait before they reload. strong_migrations recommends 10 s and 3 tries.
2. **One step for each online migration?** Recommended: yes.
3. **Remarks, and never a refusal?** Recommended: yes. A program that wants to refuse can look for `-- careful` in `sqlOfWaiting` in a test.
4. **May other servers wait without an end for a running migration?** Recommended: yes. They cannot work without it, and the lock goes when its holder does.

**Later perhaps:** a field with another name than its column, like Ecto's `source:`. Then most renames need no migration. It belongs to the models, or to Finch's `Encode`.

## What was checked

- **Run today:** each case under *Motivation*. The two about waiting on PostgreSQL were the plain statements in `psql`, not a migration. Filling in batches, stopped and continued, on PostgreSQL. SQLite's new statements through Finch's driver.
- **Run as a prototype**, in a copy of `wisp_orm` whose 97 unit tests still pass: online steps, directions, giving way, the advisory lock, `waiting` with remarks, and undo. Four servers at once, the killed build, the failed unique index and one left invalid on PostgreSQL. On MySQL giving way and the online index. On SQLite an online index and its undo.
- **Simulated**, not run on servers: the releases of a renamed column.
- **Read:** the linked pages, through a tool that answers questions about them. Check quotes before using them elsewhere.
- **Not tried:** writes during an online index on MySQL (its manual allows them), limits for an online `.run`, the guard for `PRAGMA`, `Table` with an `Index`, PgBouncer, a kill between step and note, four servers on MySQL, PostgreSQL 18, MariaDB, and tables larger than memory.

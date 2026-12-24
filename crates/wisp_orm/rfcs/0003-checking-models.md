# RFC 0003: Checking models against the database

**Status:** Implemented on 24 December 2026. What it does is in the README under "Models and tables", "Migrations" and "Finding a query in a loop", and in that of `wisp_cli` under "Before a release".

**Built differently:** `scans` needs a little of the values after all. SQLite uses the index for `startsWith` only if the pattern begins with a letter, so with null every such query looked like a scan. `Meter` therefore remembers whether a text was a pattern of that form, and nothing else of it. `ready` has an error of its own, `NotReady`. A reference to a table that does not exist is a case of its own, `.pointsNowhere`. Two models that speak of the same mistake report it once.

*Today* means `90d5b11` (24 December 2026). Code marked `ignore` shows the proposal. It was compiled in a prototype outside the repository, unless the text says otherwise.

## Summary

A model's fields, its columns and the migrations are three texts that nobody compares. This proposes one function that does. It takes a list of what the models expect, and answers with every difference:

```finch,ignore
@Test
func theModelsFitTheTables() {
    #expect(migrated().andThen { db in wisp_orm.differences(db, birds.tables()) } == .ok([]))
}
```

Three small things go with it: a server that refuses to start while migrations wait, findings for the command `check` of a deployment, and `meter.scans()`, which names the queries of a test that read a whole table. Nothing here writes or proposes a migration.

## Motivation

Each row below is one mistake in a migration, run through `wisp_orm` on SQLite 3.54, PostgreSQL 17 and MySQL 8.4.

| Mistake | SQLite | PostgreSQL | MySQL |
| --- | --- | --- | --- |
| `weight: Float64?` in an `.integer` column, saving 9.5 | Kept | **Saves 10. `insert` answers 9.5** | **Saves 10. `insert` answers 9.5** |
| `upsert` twice by `byName()`, without a unique index | Error | Error | **Two rows, no error** |
| `insertUnlessTaken` by it after that | Error | Error | **A third row, and the answer `true`** |
| A field that may be nil in a `NOT NULL` column | Error, once it is nil | The same | The same |
| `SecretColumn.named("ring_hsah")` | Error, once it is used | The same | The same |
| `.references("brids")`, a table that does not exist | **Nothing in `:memory:`.** In a file, an error at the first insert | The migration fails | The migration fails |

The bold ones are silent, and lose or double data. The others wait for the first statement that meets them, which may be the page that changes a password. For a secret column that is by design: [`Shape.check`](../src/columns.finch) skips it, because the struct has no such field.

**The usual test does not help.** It runs on SQLite in memory, where the first and the last mistake look right.

**Migrations have the same gap.**

- An edited one is skipped, because [only its name is saved](../src/migrations.finch#L161). `run` answered `[]`, and `status` said `made(1)`. Roost guards against it with [a comment](../../../apps/roost/src/storage/store.finch#L24): "Never change one that was used".
- `serve` does not notice that `migrate` was forgotten. The [README of `wisp_cli`](../../wisp_cli/README.md) asks people to remember it.

The package has one such check already: [`HasMany.check`](../src/relations.finch#L93) asks the catalog for an index. This extends the idea to the rest.

## Guide-level explanation

### Say what the program expects

A model is a type, and Finch has no list of types. What a model expects is a value, though, and values of several types fit in one list as `any Expecting`:

```finch,ignore
/// What the program needs of the database.
pub func tables() -> [any wisp_orm.Expecting] {
    [
        Account.expected().secret(Account.passwordHash).unique(Account.byName()),
        Room.expected().unique(Room.byCode()),
        Answer.expected(),
        nests(),        // a HasMany
        tags()          // a ManyToMany
    ]
}
```

`expected()` comes with `Model`. It knows the table, the fields and the key. Add what a struct cannot tell: its secret columns, and the unique indexes that `upsert` and `insertUnlessTaken` rely on. Both take the values you have already, so a column of another model does not compile.

A package with tables of its own exports such a list beside its `migration()`. Its models stay private. The starter writes `wisp_queue.tables().appending(contentsOf: wisp_sessions.tables()).appending(Sighting.expected())`.

### What it says

Badly wrong tables gave these lines on PostgreSQL, among others:

```text
chk_birds.weight holds bigint, but its field is a real number
chk_birds.weight refuses null, but its field may be nil
chk_birds.ring_hash does not exist
chk_birds.ring_hsah needs a value, and the model has no field for it
no unique index of chk_birds is on exactly name
no index of chk_nests begins with bird_id
chk_nests.bird_id points at chk_nests2
```

All at once, so that one new migration can repair them. The third and fourth line together show a misspelt name. **A forgotten `secret(…)` is found the same way**, if the column needs a value.

A test on SQLite finds the mistakes of the other databases too, because it compares what was declared and not what happened to work.

### Before a server starts

```finch,ignore
starter.migrator().ready(db).mapError { e in wisp_cli.Failure.failed(f"{e}. Run `migrate` first") }?
```

The starter gets this line. The error names every migration that waits. One that only the database knows is no error, since the program may be the older one of two during a deployment.

### In a deployment

`.database(starter.migrator(), expecting: starter.tables()) { starter.open() }` adds three findings to the command `check` of [RFC 0008](../../wisp/rfcs/0008-settings.md). It ends with status 1 if a migration waits or was changed after it was made, or if a model does not fit. Run it after `migrate`, before the new version gets visitors.

### A query that reads everything

Give a page a `Meter` as its database, as for counting. Then `#expect(meter.scans() == .ok([]))`.

## Reference-level explanation

### What is compared

`differences(db, expected) -> Result<[Difference], sql.SqlError>`. A `Difference` has a `table`, a `column` and a `Mismatch`, which is an enum. So a program can filter out one that it accepts, by value and not by its text.

| | A difference | Not a difference |
| --- | --- | --- |
| **Names** | A field or secret column without a column. A table that is missing | A column that the model does not know, if it may be null or has a default |
| **Kinds** | Text, integer, real, Boolean or bytes, where the field is another of these | A Boolean in an integer column on SQLite and MySQL. A type of the database that the list does not know, such as `jsonb` or `numeric` |
| **Null** | The field may be nil and the column refuses it, or the other way round | Whatever is not known, such as null in a secret column |
| **Defaults** | A required column without a default that the model does not fill, since each insert fails | Any other default. `insert` sends every field, so it never counts |
| **Keys** | The key and each `unique(…)` need a unique index on exactly these columns, in any order. A generated number must be counted up | |
| **Relations** | No index begins with the foreign key. A foreign key points at another table than the relation. On SQLite, one that points at no table | No foreign key at all: the relation works without |

- **An index counts as unique only if it covers every row and whole columns.** Partial ones, those on expressions and MySQL's prefixes do not count. PostgreSQL must also have finished building it.
- **Lengths are not compared.** The struct has none. The rule in `wisp_input` and the `.string(100)` in the migration stay two texts.
- **Null needs one more question to the decoder.** The one behind `kindOf` notes whether a field asks for an optional. A type of your own that reads null as one of its values counts as optional.
- **A `SecretColumn` keeps its kind**, which it throws away today, so its column is compared like others.
- `columns()` written by hand is compared with the fields as well, and a forgotten one is a difference.

The catalogs are read with three statements for each table: `pragma_table_xinfo`, `pragma_index_list` and `pragma_foreign_key_list` on SQLite, `pg_attribute`, `pg_index` and `pg_constraint` on PostgreSQL, `information_schema` on MySQL. No row of a table is read, and nothing is written. For seven real models that took 1 ms on SQLite, 40 ms on PostgreSQL and 65 ms on MySQL (one run, debug build, servers in Docker on the same machine).

### One list, one function

`HasMany` and `ManyToMany` are `Expecting` themselves. `nests.check(db)` then goes, so that there is one way. A `ManyToMany` also expects a unique index on its pair, since `attach` relies on it. `BelongsTo` expects nothing: it searches by the other table's key.

### Values that are saved already

If an enum loses the case `medium`, rows with `medium` cannot be read any more. `differences` does not look for them. In a test the tables are empty, so it would find nothing, and on a real database it would read every row.

The package can do this already, for all fields and not only enums. On a copy of the real data, `Bird.query().each(db, size: 500) { _ in .ok(()) }` ended with "cannot read column size from String". Renaming a case needs a migration with an `UPDATE`. The README should say both.

### Waiting and edited migrations

- **`ready(db)`** is an error that names what waits. It is one look at the catalog and one short query.
- **`status(db)` stops creating its table.** Asking must not write, and a server's account may not be allowed to. No table means that everything waits.
- **Each migration is saved with a mark**, a SHA-256 of its steps. They are values, so comments and layout do not change it. `undo` is not part of it, because adding one later is fine. `status` then answers `.edited(run)`.
- **The mark is made of a text written for this purpose**, neither of the SQL nor of the debug text. The SQL changes when this package improves, as it did when `references` began to make an index. Then every migration would look edited. The text has a version (`1:`), and a mark of another version is not compared.
- An existing table of migrations gets the new column at the next `run`. What was made before has no mark, and is never called edited.
- **`run` does not refuse because of an edit.** The change was made, the tables may be right, and a deployment that stops there helps nobody. Only `check` and `migrate:status` report it.

### Where each check runs

| | Test | `check` | Start of a server |
| --- | --- | --- | --- |
| `differences` | Yes | Yes, once no migration waits | **No** |
| Waiting | No meaning | Yes | Yes, `ready` |
| Edited | No meaning | Yes | No |
| `scans` | Yes | No | No |

A server should refuse to start only for a reason without doubt. A migration that waits is one. A kind that this package judged wrongly is not, and it would take a working site down.

### `meter.scans()`

`Meter` remembers each text. `scans()` sends those that read or change rows once more, behind `EXPLAIN QUERY PLAN` and with null for every value. It names a statement if SQLite would go through a whole table and the statement has a `WHERE` or needs a sort. `fetchAll` and `count` without a filter mean the whole table, so they are left out. So is a list of the newest 50 by key.

**It works only on SQLite. Elsewhere it answers with an error, never with an empty list.** This is what the three said about a condition with an index:

| | Empty | 3 rows | 3 rows, after `ANALYZE` | 20,000 rows, after `ANALYZE` |
| --- | --- | --- | --- | --- |
| SQLite | Index | Index | Index for `=`, **scan** for a range | Index |
| PostgreSQL | Index | Index | **Scan** | Index |
| PostgreSQL, `enable_seqscan = off` | Index | Index | Index | Index |
| MySQL | Index | Index | Index | Index |

- Without `ANALYZE`, all 12 plans of SQLite were the same on 0, 3 and 20,000 rows. So a nearly empty table is as good as a full one, and tests do not run `ANALYZE`.
- PostgreSQL [reads small tables whole](https://www.postgresql.org/docs/17/using-explain.html) "whether indexes are available or not". Whether it does so depends on whether its cleaner has run, so a test would fail now and then. Turning `enable_seqscan` off cures that. But null as a value gives an empty plan there, so `Meter` would have to keep values, which it promises not to.
- **A plan alone is not enough.** For `WHERE place = ? ORDER BY id LIMIT 50` without an index on `place`, SQLite says `SCAN … USING INDEX`, exactly as for the newest 50. Hence the look for `WHERE`.
- It finds `startsWith`, which reads the whole table on SQLite and in this PostgreSQL. MySQL used the index. A test on SQLite can therefore complain about what is fast on MySQL.
- SQLite [warns](https://www.sqlite.org/eqp.html) that the text of its plans may change. The package's own tests need one query of each sort, so that a new SQLite is noticed there and not by users.

### Why no migrations are made, nor suggested

**A comparison cannot tell a renamed column from a new one.** Both are one name too many and one too few. The first needs `renameColumn`. A generator that takes it for the second writes "drop and add", and the data is gone. Django asks the developer, and [people still lost data](https://groups.google.com/g/django-users/c/DowWc2MRds0/m/KYbV___rBgAJ). Exposed [writes the pair](https://www.jetbrains.com/help/exposed/migrations.html) and asks for a review.

**A printed suggestion has the same fault**, and gets pasted. It also could not be complete. A `String` field may be `.text`, `.string(100)` or point at a UUID, and only a person knows what the old rows should get. Each message says what both sides are, which is all that is known.

### What stays in the application

Its list of tables, which it has to keep complete. Triggers, views and `CHECK` rules. Whether the program before this one still works on the new tables: for that, run its own `check` against them.

## Drawbacks

- **A forgotten entry in the list is not noticed.** Neither is a forgotten `unique(byName())`, which matters most on MySQL. It stands beside the model's other uses, but nothing forces it.
- About 250 lines in the prototype, with SQL for three catalogs that has to be kept right.
- `routes` of the starter builds the kernel as well, so it needs a migrated database after this.
- If a field without a default is an enum, the decoder stops there. The kinds and nulls of the fields after it are not compared. Their names are.
- Narrow integers made by hand, such as `smallint`, count as integers, though a large `Int` does not fit.

## Rationale and alternatives

- **Do nothing.** Then wrong rows on MySQL and rounded numbers stay silent.
- **`Bird.check(db)` for each model.** One line for each in the test, the first problem ends it, and private models of a package could not be checked. A list also serves the command.
- **An error instead of a list.** `check(db)?` is shorter, but **a test that returns an error passes** in Finch today, so it would check nothing. With `#expect(… == .ok([]))` the failed test prints every difference.
- **Run all migrations in a second, empty database and compare the two**, as Prisma does. It also sees what no model names. It needs the right to create databases, and a mark finds the commonest cause for less.

### What belongs in Finch

Not this. Other programs want to read a catalog too, but what counts as a difference is a matter of taste, and nothing here needs the runtime.

The compiler could help. A list of a struct's fields, with whether each is optional, would end the guessing in `cells.finch` and the gap after a required enum. Constants on types (`static let`) will make this read `unique(Account.byName)`. Nothing here depends on them.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Django** | [`makemigrations --check`](https://docs.djangoproject.com/en/stable/ref/django-admin/) fails if models changed without a migration, `migrate --check` if one waits. System checks that need the database run only with `--database` | Two questions, each with an exit code for a build. Here the first asks the database, since migrations are written by hand |
| **Exposed** | [`statementsRequiredForDatabaseMigration`](https://www.jetbrains.com/help/exposed/migrations.html) gives SQL, also with `DROP`. Changing tables at the start is [deprecated](https://jetbrains.github.io/Exposed/api/exposed-jdbc/org.jetbrains.exposed.v1.jdbc/-schema-utils/create-missing-tables-and-columns.html) (s) | They went back from acting to proposing. We stop one step earlier |
| **Hibernate** | `validate` compares at the start, and [refuses `NUMERIC` for a `Long`](https://vladmihalcea.com/how-to-fix-wrong-column-type-encountered-schema-validation-errors-with-jpa-and-hibernate/) that worked. An update once [took correct UUID columns for wrong](https://lists.jboss.org/archives/list/hibernate-issues@lists.jboss.org/2023/4/?page=47) (s) | Compare five broad kinds and not types, pass over what is unknown, and never stop a server for it |
| **Rails** | Reads columns from the table. [`check_all_pending!`](https://api.rubyonrails.org/classes/ActiveRecord/Migration.html) raises if migrations wait. `schema.rb` [cannot say everything](https://guides.rubyonrails.org/active_record_migrations.html), and an edited migration "will do nothing" | People add [active_record_doctor](https://raw.githubusercontent.com/gregnavis/active_record_doctor/master/README.md) for unique indexes, nulls and foreign keys. Our list is much the same, and built in |
| **Ecto** | [`CheckRepoStatus`](https://phoenix-ecto.hexdocs.pm/Phoenix.Ecto.CheckRepoStatus.html) raises for a request while migrations wait. An option stops it from creating its table. Schemas are not compared (from memory) | Asking must not write |
| **Prisma** | Replays the migrations in a [shadow database](https://www.prisma.io/docs/orm/prisma-migrate/understanding-prisma-migrate/shadow-database) to find drift. A checksum finds edited ones. Then `migrate dev` [asks to reset the database](https://www.prisma.io/docs/orm/prisma-migrate/workflows/troubleshooting) | Report, and leave the cure to people |
| **Flyway** | Checksums of files. Different line endings on Windows [broke them](https://groups.google.com/g/flyway-dev/c/i-zW3C3NFV4), and that was not fixed | Mark the meaning and not the text |
| **sqlx** | Sends each query to a database [while compiling](https://docs.rs/sqlx/latest/sqlx/macro.query.html). Builds need a database or a saved copy of its answers. A null for a `NOT NULL` column still fails only when it runs | The strongest check, and it needs macros. A test is our compile time |

## Verification

- For each row of the table under *What is compared*: one wrong table that gives exactly this difference, on all three databases.
- No false alarm on the models of `wisp_queue`, `wisp_sessions`, roost and the starter, on all three. If a correct table made by hand is refused, that kind becomes unknown.
- A migration whose steps change gets another mark. One that only gets an `undo` does not. The marks of a few fixed migrations stand in a test as text, so that nobody changes how they are made by accident.

## Plan

Each step can land alone.

1. `Migrator.ready`, a `status` that does not write, the finding for waiting migrations, and the line in the starter. If RFC 0008 is not accepted, or comes later, the command is called `migrate:check` and does only this.
2. `Expected`, `differences` and `tables()` of the two packages, with a test in each. `check` compares too.
3. Relations in the same list. `HasMany.check` and `ManyToMany.check` go.
4. The mark, and `.edited`.
5. `meter.scans()`.

## Unresolved questions

1. **A list of differences rather than an error?** Recommended: yes. A failed `#expect` then shows them all, and a returned error would pass.
2. **Is a column that may be null a difference if its field is not optional?** Recommended: yes. One row with null makes every list that contains it fail.
3. **Should `serve` of the starter refuse to start while migrations wait?** Recommended: yes, and it should not run them itself.
4. **Should an edited migration be reported only, and `run` go on?** Recommended: yes.
5. **Is `scans` for SQLite alone enough?** Recommended: yes. The indexes are the same on all three. Add PostgreSQL when somebody has a query that only it judges differently.
6. **Remove `check` from the relations?** Recommended: yes. Nobody outside the tests of this package uses it.

## Future possibilities

`scans` on PostgreSQL, with `enable_seqscan` off and with values. The kinds for times in [RFC 0002](0002-times.md) would add a word to those compared here.

## What was checked

- **Run today, on all three databases:** every mistake under *Motivation*, and an edited migration.
- **Run in a prototype, on all three:** `differences` on right and wrong tables and on copies of the seven real models (queue, sessions, roost, starter), without a false alarm. A list of mixed types. `ready`, `status` without writing, the mark, and an old table of migrations that gets the new column. The plans of 12 queries on 3 and on 20,000 rows, and on empty tables. The existing tests of `wisp_orm`, `wisp_cli`, `wisp_queue` and `wisp_sessions` still passed.
- **Run, about Finch:** a returned `.err` passes a test.
- **Run on SQLite only:** `scans`, partial and expression indexes, a foreign key to no table, and the starter with `serve`, `migrate` and `migrate:check`.
- **Not tried:** partial indexes on PostgreSQL, prefixes on MySQL, accounts that may only read, schemas other than the usual one, MariaDB, several servers adding the new column at once.
- **Read:** the linked pages, those marked (s) only as a search result.

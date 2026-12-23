# wisp_orm

Structs as rows. It works with SQLite, PostgreSQL and MySQL through the standard library's `sql.SqlExecutor`, with or without the `wisp` framework.

```finch
import sql
import sqlite
import wisp_orm

struct Bird: Encode, Decode, Equatable {
    let id: Int = 0
    let name: String
    let weight: Float64? = nil
}

impl wisp_orm.Model for Bird {
    static func table() -> String { "birds" }
}

func main() -> Result<Void, sql.SqlError> {
    let db = sqlite.inMemory()?
    _ = wisp_orm.Migrator.new([
        wisp_orm.Migration.new("2026_12_21_birds", [
            .create(wisp_orm.Table.new("birds").id().column("name", .string(100)).column(wisp_orm.Column.of("weight", .real).optional()))
        ])
    ]).run(db)?

    let wren = Bird(name: "Wren", weight: .some(9.5)).insert(db)?
    wren.copy(weight: .some(9.0)).save(db)?
    let light = Bird.query().filter("weight", .less, 20.0).sorted(by: "name").limit(50).fetch(db)?
    print(f"{light.count} light birds, the first with id {wren.id}")
    return .ok(())
}
```

There is no mapping to write. The compiler makes `Encode` and `Decode`, and `wisp_orm` reads the columns from them: `commonName` is the column `common_name`. A list, a nested struct or an enum case with values is stored as JSON. An enum case without values is stored as its name.

## Queries are values

Each method answers with a new query, so one can be shared and narrowed in several ways. Nothing is sent before a method that takes the database.

| To | Write |
| --- | --- |
| Compare | `.filter("weight", .atLeast, 10.0)`, `.filter("name", .startsWith, text)` |
| Choose among values | `.filter("id", among: ids)` |
| Accept one of several conditions | `.filter(either: [Filter.on("wild", true), Filter.on("weight", .more, 50.0)])` |
| Apply an optional search field | `.when(search) { query, text in query.filter("name", .contains, text) }` |
| Read the first rows | `.limit(50).fetch(db)` |
| Read all, or get an error if there are too many | `.atMost(1_000).fetch(db)` |
| Read all, however many | `.fetchAll(db)` |
| Read only some columns | `.only<BirdLine>().limit(50).fetch(db)` |
| Get one page and the total | `.page(db, number: 2, size: 20)` |
| Go on where a list stopped, in any order | `.part(db, after: cursor, size: 50)` |
| Go on after a key, however long the table | `.after(db, lastId, limit: 50)` |
| Work through a whole table | `.each(db, size: 500) { birds in ... }` |
| Change rows without reading them | `.update(db, [Change.add("sightings", 1)])` |
| Change or delete a whole table | `.everyRow().delete(db)` |
| Use SQL that is missing here | `.filter(.raw("length(name) > ?", [.int(3)]))` |

`fetchAll` holds every row in memory at once, so keep it for tables that stay small. `limit` and `atMost` come last: they give a `Bounded`, which can only leave out rows with `skipping` and be fetched. Counting or deleting with a limit does not compile. `update` and `delete` without a filter are errors unless you write `everyRow()`, so a forgotten filter cannot empty a table. `after` and `each` go by key, and answer with an error if the query has another order. `.neither` finds every row for which its conditions do not hold, so a bird without a weight is among those that are not light. Comparing with null by `.less` and the like is an error.

For joins, groups and the like, write the SQL and say what a row looks like:

```finch,ignore
struct Member: Encode, Decode { let id: Int; let displayName: String; let role: String }

let members = wisp_orm.Sql<Member>.of("""
    SELECT p.id, p.display_name, g.role FROM grants g JOIN people p ON p.id = g.person WHERE g.doc = ?
    """, [.int(doc)]).atMost(500).fetch(db)?
```

Columns are found by name, so use `AS` where one differs. A missing column is an error even if there are no rows, so a test on an empty table finds a wrong name. `atMost` adds a `LIMIT` and `fetchAll` sends the text as it is.

Values are always sent apart from the SQL. A column that the model does not have is an error, so a sort order from a client cannot do harm. Only the text of `.raw` is taken as it is.

## Only some columns

A list rarely needs the long text of each row. Declare a struct with the fields it does need, and `only` reads just those columns:

```finch,ignore
struct BirdLine: Encode, Decode { let id: Int; let name: String }

let lines = Bird.query().sorted(by: "name").only<BirdLine>().limit(50).fetch(db)?
```

There is nothing to convert, and the result can be sent as JSON. `only` comes after filters and orders, which may use the other columns, and before `limit`, `atMost`, `fetchAll`, `page` or `part`. A field that is no column of the model is an error, and nothing is sent. A field that is an enum needs a default.

## Lists that go on

`page` counts every row, and the database reads all the pages before the one you ask for. `part` does neither, so it suits long lists and endless scrolling:

```finch,ignore
let birds = Bird.query().sorted(by: "name")
let from = birds.cursor(req.query("after")).mapError { e in Abort.badRequest(f"{e}") }?
let part = birds.part(db, after: from, size: 50).orAbort()?
return wisp.json(part)      // {"items": [...], "next": "eyJv..."}
```

`next` is a text that the client sends back as it is, and null at the end. `cursor` refuses a text that is damaged or belongs to another order. Rows that are added or deleted meanwhile do not move the others. The order may mix directions and have columns that can be null.

- Make an index on the columns of the order, in the same directions, with the key last. Without it, each part sorts every row.
- A cursor holds the sorted values of one row, and anyone can read them. So do not sort by something secret.
- It is no permission either. Give the query the same filters each time.

## Relations

```finch,ignore
let nests = wisp_orm.HasMany<Bird, Nest>.by("bird_id")
let found = nests.load(db, for: birds)?            // one query, however many birds
for bird in birds { print(found.of(bird).count) }

let breeding = Bird.query().filter(nests.having(Nest.query().filter("eggs", .more, 0)))
```

`BelongsTo` goes the other way, and `ManyToMany` works through a table of pairs, with `attach`, `detach` and `set`.

## Finding a query in a loop

Calling `find` or `insert` for each record of a list sends one statement for each. `Meter` finds that. It is a database like any other, so give it to the code that you want to check:

```finch,ignore
let meter = wisp_orm.Meter.over(db, repeats: 10)
let page = birdsPage(meter)?
#expect(meter.count() == 3)
```

The same text sent an eleventh time is an error that names it. Without `repeats` it only counts, and `meter.statements()` lists each text with how often it was sent. Use it in tests, or give each request its own. Batches repeat their text for every 500 records, so allow for that where thousands are expected.

`load`, `insertAll`, `attach` and `detach` take one statement for every 500 records, and `ManyToMany.load` two. `src/meter_tests.finch` checks these and the others.

## Migrations

A migration is a list of steps, and steps are values, so most can be taken back without writing how. A step that throws something away needs `undo`. `run` is safe when several servers start at once. On SQLite and PostgreSQL a migration is made as a whole or not at all. MySQL cannot take back changes to tables. There a migration that fails is not recorded, but the steps before the failure stay and have to be undone by hand.

## In a wisp handler

`sql.SqlError` is an `AbortError`, so `.orAbort()?` works on every result here. A broken constraint is answered with 409. What the database said never reaches the client.

## Limits

- The tests always run against SQLite. `tests/databases.finch` says how to run the same checks against PostgreSQL and MySQL. They pass on PostgreSQL 17 and MySQL 8.4.
- Without TLS, Finch's MySQL driver logs in with a password only on this machine, or if the server has seen that password since it started.
- `upsert` never writes over a row that only another unique index brought up. On MySQL, which cannot be told the index, that takes a second statement unless a row was changed.
- A model has one key column. A table with several can be used through `ManyToMany` or plain `sql`.
- A `[UInt8]` field would be stored as a JSON list. Read and write large binary values with `sql`.
- SQLite checks references only on connections with `PRAGMA foreign_keys = ON`. `sqlite.openPool` sets that for a file. For `:memory:`, and with `sqlite.open`, you have to.
- If a field without a default is an enum, or a type that checks what it reads, list the columns in `columns()`. The error says so.

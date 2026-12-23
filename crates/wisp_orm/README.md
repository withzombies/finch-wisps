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

impl Bird {
    static func id() -> wisp_orm.Column<Bird, Int> { wisp_orm.Column.named("id") }
    static func name() -> wisp_orm.Column<Bird, String> { wisp_orm.Column.named("name") }
    static func weight() -> wisp_orm.OptionalColumn<Bird, Float64> { wisp_orm.OptionalColumn.named("weight") }
}

impl wisp_orm.Model for Bird {
    static func table() -> String { "birds" }
    static func key() -> wisp_orm.Key<Bird, Int> { wisp_orm.Key.generated(Bird.id()) }
}

func main() -> Result<Void, sql.SqlError> {
    let db = sqlite.inMemory()?
    _ = wisp_orm.Migrator.new([
        wisp_orm.Migration.new("2026_12_21_birds", [
            .create(wisp_orm.Table.new("birds").id().column("name", .string(100)).column(wisp_orm.NewColumn.of("weight", .real).optional()))
        ])
    ]).run(db)?

    let wren = Bird(name: "Wren", weight: .some(9.5)).insert(db)?
    wren.copy(weight: .some(9.0)).save(db)?
    let light = Bird.query()
        .filter(Bird.weight().below(20.0))
        .sorted(by: Bird.name().ascending())
        .limit(50)
        .fetch(db)?
    print(f"{light.count} light birds, the first with id {wren.id}")
    return .ok(())
}
```

There is no mapping to write. The compiler makes `Encode` and `Decode`, and `wisp_orm` reads the columns from them: `commonName` is the column `common_name`. A list, a nested struct or an enum case with values is stored as JSON. An enum case without values is stored as its name.

## Columns

Declare the columns that you filter, sort or change, one line for each. The others need nothing. `bird.weight` is the value and `Bird.weight()` is the column. Use an `OptionalColumn` for a field that may be null. Nothing checks this. A plain `Column` there has no `isMissing` and cannot be set to nil, and its `differs` leaves out the rows without a value.

A column knows its model and its type, so most mistakes do not compile:

```finch,compile_fail
let light = Bird.query().filter(Bird.weight().below("20"))
```

```text
error[E0371]: type mismatch in argument: expected `Float64`, found `String`
   |
23 |     let light = Bird.query().filter(Bird.weight().below("20"))
   |                                                         ^^^^ expected `Float64`, found `String`
```

A misspelt `Bird.wieght()` gives `` type `Bird` has no static method or case `wieght` ``. A column of another model gives `` expected `Filter<Bird>`, found `Filter<Nest>` ``.

The compiler cannot compare the declaration with the struct. That happens when a statement is made, and nothing is sent if they differ. A wrong name is `.columnNotFound("birds.nmae")`. A wrong type is `.syntax("the column birds.name is declared as an integer, but its field is text")`. Only text and numbers are told apart, because databases do compare numbers of two sorts. So `Column<Bird, Int>` on a Boolean field adds up to the number of rows that are true.

Types that are saved alike count as the same, so a column of an enum may be declared as `Column<Bird, String>` as well, to search in its text. Two different enums are both text, so there a mix-up is not noticed. The type of a list or a dictionary is not compared at all.

A struct of your own is saved as JSON, and JSON is compared as text: `{"value":9}` comes after `{"value":10}`. For money and the like, write how it is saved, and then it can be compared, sorted and added up:

```finch,ignore
struct Cents: Equatable { let value: Int }

impl Encode for Cents {
    func encode<E: Encoder>(to encoder: E) -> Result<Void, EncodeError> { encoder.integer(self.value) }
}
impl Decode for Cents {
    static func decode<D: Decoder>(from decoder: D) -> Result<Cents, DecodeError> {
        decoder.integer().map { value in Cents(value: value) }
    }
}
impl wisp_orm.Amount for Cents {}      // for plus and sum
```

A model has functions named `key`, `table`, `columns`, `query`, `order` and `find` already. If a field has such a name, give the function of its column another one.

## Keys

| The key is | Write |
| --- | --- |
| A number that the database chooses | `Key.generated(Bird.id())`, and give the field a default of 0 |
| A value of your own | `Key.of(Beat.name())` |
| Two or three columns together | `Key.of(Grant.document(), Grant.person())` |

```finch,ignore
impl wisp_orm.Model for Grant {
    static func table() -> String { "grants" }
    static func key() -> wisp_orm.Key<Grant, (String, Int)> { wisp_orm.Key.of(Grant.document(), Grant.person()) }
}

let grant = Grant.find(db, ("letter", 7))?
```

`insert` leaves out a generated key that is 0 and answers with the record as saved. In any other key, 0 is a value like the rest. `save` is an error if no row has the key, and `delete` then answers with false. Numbers, text, dates and times can be keys. An enum or struct of your own needs one more line:

```finch,ignore
impl wisp_orm.KeyValue for Size {
    func keyValues() -> Result<[sql.SqlValue], sql.SqlError> { wisp_orm.saved(self) }
}
```

`upsert` and `insertUnlessTaken` take a `Key` too, for the unique index that decides whether a row is there already. Give it a name beside the columns:

```finch,ignore
impl Bird {
    static func byName() -> wisp_orm.Key<Bird, String> { wisp_orm.Key.of(Bird.name()) }
}

Bird(name: "Wren", weight: .some(9.5)).upsert(db, conflict: Bird.byName())?
```

The type has to be written out, so `conflict: Key.of(Bird.name())` does not compile. Without a name, write `Key<Bird, String>.of(Bird.name())`.

## Queries are values

Each method answers with a new query, so one can be shared and narrowed in several ways. Nothing is sent before a method that takes the database.

| To | Write |
| --- | --- |
| Compare | `.filter(Bird.weight().atLeast(10.0))`, `.filter(Bird.name().startsWith(text))` |
| Find rows without a value, or with one | `.filter(Bird.weight().isMissing())`, `.filter(Bird.weight().isPresent())` |
| Choose among values | `.filter(Bird.id().among(ids))` |
| Choose among what another query finds | `.filter(Bird.id().within(Nest.query().selecting(Nest.birdId())))` |
| Accept one of several conditions | `.filter(.either([Bird.isWild().equals(true), Bird.weight().above(50.0)]))` |
| Refuse several conditions | `.filter(.neither([Bird.weight().below(20.0)]))` |
| Apply an optional search field | `.when(search) { query, text in query.filter(Bird.name().contains(text)) }` |
| Sort by two columns | `.sorted(by: Bird.weight().descending()).sorted(by: Bird.name().ascending())` |
| Read one row by its key | `.find(db, 3)` on the model, or `.keyed(3)` on a query |
| Read the first rows | `.limit(50).fetch(db)` |
| Read all, or get an error if there are too many | `.atMost(1_000).fetch(db)` |
| Read all, however many | `.fetchAll(db)` |
| Read only some columns | `.only<BirdLine>().limit(50).fetch(db)` |
| Get one page and the total | `.page(db, number: 2, size: 20)` |
| Go on where a list stopped, in any order | `.part(db, after: cursor, size: 50)` |
| Work through a whole table | `.each(db, size: 500) { birds in ... }` |
| Change rows without reading them | `.update(db, [Bird.sightings().plus(1), Bird.weight().to(nil)])` |
| Add up, or find the least and the most | `.sum(db, Bird.sightings())`, `.least(db, Bird.weight())`, `.most(db, Bird.weight())` |
| Change or delete a whole table | `.everyRow().delete(db)` |
| Use SQL that is missing here | `.filter(.raw("length(name) > ?", [.int(3)]))` |

`fetchAll` holds every row in memory at once, so keep it for tables that stay small. `limit` and `atMost` come last: they give a `Bounded`, which can only leave out rows with `skipping` and be fetched. Counting or deleting with a limit does not compile. `update` and `delete` without a filter are errors unless you write `everyRow()`, so a forgotten filter cannot empty a table. `each` goes by key, and answers with an error if the query has another order. `.neither` finds every row for which its conditions do not hold, so a bird without a weight is among those that are not light. No comparison takes null, so ask for missing values with `isMissing`. `differs` on an optional column also finds the rows without a value.

`sum`, `least` and `most` answer with the type of the column, or nil if no row has a value. Adding to a struct that is saved as JSON is an error, and nothing is sent.

For joins, groups and the like, write the SQL and say what a row looks like:

```finch,ignore
struct Member: Encode, Decode { let id: Int; let displayName: String; let role: String }

let members = wisp_orm.Sql<Member>.of("""
    SELECT p.id, p.display_name, g.role FROM grants g JOIN people p ON p.id = g.person WHERE g.doc = ?
    """, [.int(doc)]).atMost(500).fetch(db)?
```

Columns are found by name, so use `AS` where one differs. A missing column is an error even if there are no rows, so a test on an empty table finds a wrong name. `atMost` adds a `LIMIT` and `fetchAll` sends the text as it is.

Values are always sent apart from the SQL. Only the text of `.raw` is taken as it is.

A client may choose the order by the name of a column. The answer is nil if the model has no such column. Any other column will do, so check the name yourself if some are secret:

```finch,ignore
let order = Bird.order(named: req.query("sort") ?? "name").orNotFound("sort order")?
let birds = Bird.query().sorted(by: order).limit(50).fetch(db).orAbort()?
```

## Only some columns

A list rarely needs the long text of each row. Declare a struct with the fields it does need, and `only` reads just those columns:

```finch,ignore
struct BirdLine: Encode, Decode { let id: Int; let name: String }

let lines = Bird.query().sorted(by: Bird.name().ascending()).only<BirdLine>().limit(50).fetch(db)?
```

There is nothing to convert, and the result can be sent as JSON. `only` comes after filters and orders, which may use the other columns, and before `limit`, `atMost`, `fetchAll`, `page` or `part`. A field that is no column of the model is an error, and nothing is sent. A field that is an enum needs a default.

## Lists that go on

`page` counts every row, and the database reads all the pages before the one you ask for. `part` does neither, so it suits long lists and endless scrolling:

```finch,ignore
let birds = Bird.query().sorted(by: Bird.name().ascending())
let from = birds.cursor(req.query("after")).mapError { e in wisp.Abort.badRequest(f"{e}") }?
let part = birds.part(db, after: from, size: 50).orAbort()?
return wisp.json(part)      // {"items": [...], "next": "eyJv..."}
```

`next` is a text that the client sends back as it is, and null at the end. `cursor` refuses a text that is damaged or belongs to another order. Rows that are added or deleted meanwhile do not move the others. The order may mix directions and have columns that can be null.

- Make an index on the columns of the order, in the same directions, with the key last. Without it, each part sorts every row.
- A cursor holds the sorted values of one row, and anyone can read them. So do not sort by something secret.
- It is no permission either. Give the query the same filters each time.

## Relations

```finch,ignore
let nests = wisp_orm.HasMany<Bird, Nest>.by(Nest.birdId())
let found = nests.load(db, for: birds)?            // one query, however many birds
for bird in birds { print(found.of(bird).count) }

let breeding = Bird.query().filter(nests.having(Nest.query().filter(Nest.eggs().above(0))))
```

The foreign key must have the type of the key it points at. A text column here does not compile. An `OptionalColumn` is fine.

`BelongsTo` goes the other way, and `ManyToMany` works through a table of pairs, with `attach`, `detach` and `set`. That table has no model, so its name and columns are strings:

```finch,ignore
let owner = wisp_orm.BelongsTo<Nest, Bird>.by(Nest.birdId())
let tags = wisp_orm.ManyToMany<Bird, Tag>.through("bird_tags", "bird_id", "tag_id")
```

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

A migration is a list of steps, and steps are values, so most can be taken back without writing how. A step that throws something away needs `undo`. The columns here are `NewColumn`s with plain names, because a migration describes the table as it was that day, and the struct may change later. `run` is safe when several servers start at once. On SQLite and PostgreSQL a migration is made as a whole or not at all. MySQL cannot take back changes to tables. There a migration that fails is not recorded, but the steps before the failure stay and have to be undone by hand.

## In a wisp handler

`sql.SqlError` is an `AbortError`, so `.orAbort()?` works on every result here. A broken constraint is answered with 409. What the database said never reaches the client.

## Limits

- The tests always run against SQLite. `tests/databases.finch` says how to run the same checks against PostgreSQL and MySQL. They pass on PostgreSQL 17 and MySQL 8.4.
- Without TLS, Finch's MySQL driver logs in with a password only on this machine, or if the server has seen that password since it started.
- `upsert` never writes over a row that only another unique index brought up. On MySQL, which cannot be told the index, that takes a second statement unless a row was changed.
- A relation needs a key of one column. For others, use `Sql`.
- A key of four or more columns is written `Key<Seat, (Int, Int, String)>.of(a, b, c).and(d)`, and its value is `((a, b, c), d)`. `finch lint` warns of a tuple of three (L0004). `Key<Seat, (Int, Int)>.of(a, b).and(c)` avoids that.
- A sum of integers that is too large for an `Int` is an error.
- A `[UInt8]` field would be stored as a JSON list. Read and write large binary values with `sql`.
- SQLite checks references only on connections with `PRAGMA foreign_keys = ON`. `sqlite.openPool` sets that for a file. For `:memory:`, and with `sqlite.open`, you have to.
- If a field without a default is an enum, or a type that checks what it reads, list the columns in `columns()`. The error says so.

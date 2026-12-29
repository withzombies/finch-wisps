# wisp_orm

Structs as rows. It works with SQLite, PostgreSQL and MySQL through the standard library's `sql.SqlExecutor`, with or without the `wisp` framework.

```finch
import sql
import sqlite
import wisp_orm

struct Bird: Encode, Decode, Equatable {
    let id: wisp_orm.Uuid = .unset
    let name: String
    let weight: Float64? = nil
}

impl Bird {
    static let id = wisp_orm.Column<Bird, wisp_orm.Uuid>(name: "id")
    static let name = wisp_orm.Column<Bird, String>(name: "name")
    static let weight = wisp_orm.OptionalColumn<Bird, Float64>(name: "weight")
}

impl wisp_orm.Model for Bird {
    static func table() -> String { "birds" }
    static func key() -> wisp_orm.Key<Bird, wisp_orm.Uuid> { wisp_orm.Key.generated(Bird.id) }
}

func main() -> Result<Void, sql.SqlError> {
    let db = sqlite.inMemory()?
    _ = wisp_orm.Migrator.new([
        wisp_orm.Migration.new("2026_12_21_birds", [
            .create(wisp_orm.Table.new("birds").id(.uuid).column("name", .string(100)).column(wisp_orm.NewColumn.of("weight", .real).optional()))
        ])
    ]).run(db)?

    let wren = Bird(name: "Wren", weight: .some(9.5)).insert(db)?
    wren.copy(weight: .some(9.0)).save(db)?
    let light = Bird.query()
        .filter(Bird.weight.below(20.0))
        .sorted(by: Bird.name.ascending())
        .limit(50)
        .fetch(db)?
    print(f"{light.count} light birds, the first with id {wren.id}")
    return .ok(())
}
```

There is no mapping to write. The compiler makes `Encode` and `Decode`, and `wisp_orm` reads the columns from them. The field `commonName` becomes the column `common_name`. A list, set, dictionary, nested struct or enum case with values is stored as JSON in one text column. An enum case without values is stored as its name.

## Columns

Declare the columns that you filter, sort or change, one line for each. The others need nothing. `bird.weight` is the value and `Bird.weight` is the column. Use an `OptionalColumn` for a field that may be null. A plain `Column` there finds the same rows, but has no `isMissing` and cannot be set to nil.

A column knows its model and its type, so most mistakes do not compile:

```finch,compile_fail
let light = Bird.query().filter(Bird.weight.below("20"))
```

```text
error[E0371]: type mismatch in argument: expected `Float64`, found `String`
   |
23 |     let light = Bird.query().filter(Bird.weight.below("20"))
   |                                                         ^^^^ expected `Float64`, found `String`
```

**MySQL compares text without regard to capitals and accents**, so there `equals("wren")` finds `Wren` as well, and a unique index refuses the second of the two. SQLite and PostgreSQL tell them apart. Where that matters, compare a hash of the text.

A misspelt `Bird.wieght` gives `` type `Bird` has no static method or case `wieght` ``. A column of another model gives `` expected `Filter<Bird>`, found `Filter<Nest>` ``.

The compiler cannot compare the declaration with the struct. That happens when a statement is made, and nothing is sent if they differ. A wrong name is `.columnNotFound("birds.nmae")`. A wrong type is `.syntax("the column birds.name is declared as an integer, but its field is text")`. Only text and numbers are told apart, because databases do compare numbers of two sorts. So `Column<Bird, Int>` on a Boolean field adds up to the number of rows that are true.

Types that are saved alike count as the same, so a column of an enum may be declared as `Column<Bird, String>` as well, to search in its text. Two different enums are both text, so there a mix-up is not noticed. The type of a list, set or dictionary is not compared at all.

A struct of your own is saved as JSON, and JSON is compared as text: `{"value":9}` comes after `{"value":10}`. So `above`, `raised`, `most` and the like are errors if there are numbers in it. `equals` works, and so does `sorted`, though in the order of the text. For money and the like, write how it is saved, and then it can be compared, sorted and added up:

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
| A UUID | `Key.generated(Bird.id)`, a field `let id: wisp_orm.Uuid = .unset`, and `.id(.uuid)` in the table |
| A number that the database counts up | `Key.generated(Bird.id)`, a field `let id: Int = 0`, and `.id(.counted)` in the table |
| A value of your own | `Key.of(Beat.name)` |
| Two or three columns together | `Key.of(Grant.document, Grant.person)` |

```finch,ignore
impl wisp_orm.Model for Grant {
    static func table() -> String { "grants" }
    static func key() -> wisp_orm.Key<Grant, (String, Int)> { wisp_orm.Key.of(Grant.document, Grant.person) }
}

let grant = Grant.find(db, ("letter", 7))?
```

**Take a UUID unless there is a reason not to.** It can stand in an address without telling how many rows there are or what the next one is called, and any server can make one before anything is saved. A counted number is smaller, and suits rows that nobody outside sees and whose order matters, such as jobs in a queue.

- `insert`, `insertAll` and `upsert` give a record that is `.unset` a new UUID. A record that has one keeps it, so `Uuid.fresh()?` lets you know the id first.
- They are of version 7, which begins with the time. So sorting by the key gives the order in which rows were made, except within one millisecond, and whoever sees an id can tell when it was made. It names a row and is no secret.
- A column that points at one is `.column(NewColumn.of("bird_id", .uuid).references("birds"))`, and its field a `wisp_orm.Uuid`. Only a key is made up: `.unset` anywhere else is null, which such a column refuses.
- `Uuid.parse(text)` reads one from an address, and is nil if it is none. In JSON it is the usual text.
- Every database stores the 36 letters. PostgreSQL has a type of its own for this, which takes less room, but it refuses the text that the driver sends.

`insert` leaves out a counted key that is 0 and answers with the record as saved. In any other key, 0 is a value like the rest. `save` is an error if no row has the key, and `delete` then answers with false. Numbers, text, dates, times and UUIDs can be keys. An enum or struct of your own needs one more line:

```finch,ignore
impl wisp_orm.KeyValue for Size {
    func keyValues() -> Result<[sql.SqlValue], sql.SqlError> { wisp_orm.saved(self) }
}
```

`upsert` and `insertUnlessTaken` take a `Key` too, for the unique index that decides whether a row is there already. Give it a name beside the columns:

```finch,ignore
impl Bird {
    static func byName() -> wisp_orm.Key<Bird, String> { wisp_orm.Key.of(Bird.name) }
}

Bird(name: "Wren", weight: .some(9.5)).upsert(db, conflict: Bird.byName())?
```

The type has to be written out, so `conflict: Key.of(Bird.name)` does not compile. Without a name, write `Key<Bird, String>.of(Bird.name)`.

To keep the newer of two rows, say what decides. The answer is whether this record was saved. It is one statement on every database, so it does not matter in which order several servers send theirs:

```finch,ignore
let isNews = fact.upsert(db, conflict: Fact.key(), keep: wisp_orm.Winner.greatest(Fact.stamp).and(Fact.node))?
```

If both are equal in that, the old row stays. `Winner` takes no `OptionalColumn`, because no comparison with null is true and a row without a value would stay for ever. `upsertAll(db, records, conflict:)` saves many, also with `keep:`. Several with the same key are saved one after another, in the order given.

## Queries are values

Each method answers with a new query, so one can be shared and narrowed in several ways. Nothing is sent before a method that takes the database.

| To | Write |
| --- | --- |
| Compare | `.filter(Bird.weight.atLeast(10.0))`, `.filter(Bird.name.startsWith(text))` |
| Find rows without a value, or with one | `.filter(Bird.weight.isMissing())`, `.filter(Bird.weight.isPresent())` |
| Choose among values | `.filter(Bird.id.among(ids))` |
| Choose among what another query finds | `.filter(Bird.id.within(Nest.query().selecting(Nest.birdId)))` |
| Accept one of several conditions | `.filter(.either([Bird.isWild.equals(true), Bird.weight.above(50.0)]))` |
| Refuse several conditions | `.filter(.neither([Bird.weight.below(20.0)]))` |
| Apply an optional search field | `.when(search) { query, text in query.filter(Bird.name.contains(text)) }` |
| Sort by two columns | `.sorted(by: Bird.weight.descending()).sorted(by: Bird.name.ascending())` |
| Read one row by its key | `.find(db, 3)` on the model, or `.keyed(3)` on a query |
| Read the first rows | `.limit(50).fetch(db)` |
| Read all, or get an error if there are too many | `.atMost(1_000).fetch(db)` |
| Read all, however many | `.fetchAll(db)` |
| Read only some columns | `.only<BirdLine>().limit(50).fetch(db)` |
| Get one page and the total | `.page(db, number: 2, size: 20)` |
| Go on where a list stopped, in any order | `.part(db, after: cursor, size: 50)` |
| Work through a whole table | `.each(db, size: 500) { birds in ... }` |
| Change rows without reading them | `.update(db, [Bird.sightings.plus(1), Bird.weight.to(nil)])` |
| Raise or lower a value, unless it is already past that | `.update(db, [Bird.sightings.raised(to: 9)])`, `lowered(to:)` |
| Set what SQL works out | `.update(db, [Bird.name.sql("UPPER(name)")])` |
| Add up, or find the least and the most | `.sum(db, Bird.sightings)`, `.least(db, Bird.weight)`, `.most(db, Bird.weight)` |
| Change or delete a whole table | `.everyRow().delete(db)` |
| Use SQL that is missing here | `.filter(.raw("length(name) > ?", [.int(3)]))` |

`fetchAll` holds every row in memory at once, so keep it for tables that stay small. `limit` and `atMost` come last: they give a `Bounded`, which can only leave out rows with `skipping` and be fetched. Counting or deleting with a limit does not compile. `update` and `delete` without a filter are errors unless you write `everyRow()`, so a forgotten filter cannot empty a table. `each` goes by key, and answers with an error if the query has another order. `.neither` finds every row for which its conditions do not hold, so a bird without a weight is among those that are not light. No comparison takes null, so ask for missing values with `isMissing`. `differs` also finds the rows without a value.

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

A client may choose an order by the name of its column, among those that you list. The answer is nil for any other name:

```finch,ignore
let order = Bird.order(named: req.query("sort") ?? "name", among: [Bird.name.ascending(), Bird.weight.descending()])
    .orNotFound("sort order")?
let birds = Bird.query().sorted(by: order).limit(50).fetch(db).orAbort()?
```

`reversed: true` turns it round. List only columns that the client may see. An order tells something about a column that is not shown, and a cursor even holds its values.

## Only some columns

A list rarely needs the long text of each row. Declare a struct with the fields it does need, and `only` reads just those columns:

```finch,ignore
struct BirdLine: Encode, Decode { let id: Int; let name: String }

let lines = Bird.query().sorted(by: Bird.name.ascending()).only<BirdLine>().limit(50).fetch(db)?
```

There is nothing to convert, and the result can be sent as JSON. `only` comes after filters and orders, which may use the other columns, and before `limit`, `atMost`, `fetchAll`, `page` or `part`. A field that is no column of the model is an error, and nothing is sent.

## What a client may set

`json.decode` of a request straight into a model would let a client set every field. `Input` reads only the columns that you take, so no second struct is needed for a new row or a partial update:

```finch,ignore
func create<DB: sql.SqlExecutor>(_ db: DB, _ me: Int, _ req: wisp.Request) -> wisp.Reply {
    let bird = wisp_orm.Input<Bird>.read(req.text()?)
        .take(Bird.name, wisp_input.length(from: 1, to: 100))
        .take(Bird.weight)
        .record(with: [Bird.ownerId.to(me)]).orAbort()?
    return wisp.json(bird.insert(db).orAbort()?, status: 201)
}

func patch<DB: sql.SqlExecutor>(_ db: DB, _ me: Int, _ id: Int, _ req: wisp.Request) -> wisp.Reply {
    let changes = wisp_orm.Input<Bird>.read(req.text()?)
        .take(Bird.name, wisp_input.length(from: 1, to: 100))
        .take(Bird.weight)
        .changes().orAbort()?
    let mine = Bird.query().keyed(id).filter(Bird.ownerId.equals(me))
    let count = mine.update(db, changes).orAbort()?
    if count == 0 && !(mine.exists(db).orAbort()?) { return .err(wisp.Abort.notFound("bird")) }
    return wisp.json(["changed": count])
}
```

- The column `common_name` is the field `commonName`. A field that was sent and not taken is an error with its name, as in `json.decode`. `read(body, ignoringUnknownKeys: true)` passes over it.
- Null clears an `OptionalColumn`, and is an error for a `Column`. A field that was not sent changes nothing.
- `record` fills the rest with the defaults of the struct. What the program gives in `with` counts more than what the client sent.
- A rule is any function from the value to a `Result` with the value to save or a `wisp_input.Problem`. [`wisp_input`](../wisp_input/README.md) has the usual ones. It does not see a null.
- Every problem is reported at once, as a `wisp_input.Refused`.

`wisp` answers them with 422 and all the fields.

## Secret columns

Leave a password's hash out of the model, and declare it as a `SecretColumn`. Then a record can be sent to a client as it is, and `save` leaves the column alone:

```finch,ignore
struct Account: Encode, Decode { let id: Int = 0; let name: String }

impl Account {
    static let passwordHash = wisp_orm.SecretColumn<Account, String>(name: "password_hash")
}

let ada = Account(name: "ada").insert(db, with: [Account.passwordHash.to(mem.Secret(hash))])?
_ = Account.query().keyed(ada.id).update(db, [Account.passwordHash.to(mem.Secret(newer))])?
```

The one place that needs it reads it into a struct of its own. Without `revealing` that is an error, and nothing is sent:

```finch,ignore
struct Login: Decode { let id: Int; let passwordHash: mem.Secret<String> }

let login = Account.query()
    .filter(Account.name.equals("ada"))
    .only<Login>().revealing(Account.passwordHash)
    .limit(1).fetch(db)?
```

`Account.tokenHash.equals(mem.Secret(hash))` finds the row of a token. A secret column cannot be sorted by, or compared in any other way. The debug text of a change or a query shows `[REDACTED]` in place of the value. As the struct has no such field, only the database notices a wrong name.

`insert`, `upsert` and `insertUnlessTaken` take any column in `with`. It counts more than the record's own field.

A `mem.Secret` cannot be a field of a model:

```finch,compile_fail
struct Account: Encode, Decode { let id: Int = 0; let passwordHash: mem.Secret<String> }
```

## Lists that go on

`page` counts every row, and the database reads all the pages before the one you ask for. `part` does neither, so it suits long lists and endless scrolling:

```finch,ignore
let birds = Bird.query().sorted(by: Bird.name.ascending())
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
let nests = wisp_orm.HasMany<Bird, Nest>.by(Nest.birdId)
let found = nests.load(db, for: birds)?            // one query, however many birds
for bird in birds { print(found.of(bird).count) }

let few = nests.load(db, for: birds, atMost: 5_000)?   // an error if all of them together have more
let counts = nests.count(db, for: birds)?              // only how many, for counts.of(bird)

let breeding = Bird.query().filter(nests.having(Nest.query().filter(Nest.eggs.above(0))))
```

The foreign key must have the type of the key it points at. A text column here does not compile. An `OptionalColumn` is fine.

`BelongsTo` goes the other way, and `ManyToMany` works through a table of pairs, with `attach`, `detach` and `set`. That table has no model, so its name and columns are strings:

```finch,ignore
let owner = wisp_orm.BelongsTo<Nest, Bird>.by(Nest.birdId)
let tags = wisp_orm.ManyToMany<Bird, Tag>.through("bird_tags", "bird_id", "tag_id")
```

Without an index on the foreign key, all of these read the whole table. `differences` finds that, see [Models and tables](#models-and-tables). For a `ManyToMany`, name `tags.reversed()` there as well if you use it.

## Finding a query in a loop

`Timed<DB>.over(db) { took in ... }` is a database too, and tells of each statement how long it took. The program decides what is slow, and a line it logs there has the id of the request. `took.text` has no values, except those that were written into the text by hand.

Calling `find` or `insert` for each record of a list sends one statement for each. `Meter` finds that. It is a database like any other, so give it to the code that you want to check:

```finch,ignore
let meter = wisp_orm.Meter.over(db, repeats: 10)
let page = birdsPage(meter)?
#expect(meter.count() == 3)
```

The same text sent an eleventh time is an error that names it. Without `repeats` it only counts, and `meter.statements()` lists each text with how often it was sent. Use it in tests, or give each request its own. Batches repeat their text for every 500 records, so allow for that where thousands are expected.

**On SQLite, `meter.scans()` names the statements that read a whole table** to choose or to sort rows. A few rows are enough, or none, so it fits in the test of a page: `#expect(meter.scans() == .ok([]))`. `fetchAll` without a filter wants the whole table and is not named. PostgreSQL and MySQL decide by the number of rows, so there it is an error. The indexes are the same on all three, except that MySQL needs none of its own for `startsWith`.

`load`, `count`, `insertAll`, `upsertAll`, `attach` and `detach` take one statement for every 500 records, and `ManyToMany.load` two. On PostgreSQL, `insertAll` sends more than 500 records with one `COPY`, which was one and a half times as fast for 2,000 and two and a half times for 100,000. A table with row-level security takes no `COPY`, so there it goes on with `INSERT`. `src/meter_tests.finch` checks these and the others.

## Migrations

A migration is a list of steps, and steps are values, so most can be taken back without writing how. A step that throws something away needs `undo`. The columns here are `NewColumn`s with plain names, because a migration describes the table as it was that day, and the struct may change later. `references` makes an index too, unless the key or an index of the new table begins with that column, or you say `indexed: false`. `dropColumn` takes the column's foreign key and its own index with it on every database. `run` is safe when several servers start at once. On SQLite and PostgreSQL a migration is made as a whole or not at all. MySQL cannot take back changes to tables. There a migration that fails is not recorded, but the steps before the failure stay and have to be undone by hand.

**An index for `startsWith`** is one of its own, `.index(startsWith: "name")` or the step `.addIndex("birds", wisp_orm.Index.startsWith("name"))`. An ordinary index does not help with that on SQLite, nor on PostgreSQL with most collations. It makes no difference to what is found. `equals` and `sorted` need the ordinary one. MySQL uses either.

**An index with directions** is `wisp_orm.Index.on(["place", "id"]).descending(["id"])`, for the step or for `.indexed(by:)` of a new table. Only a list that goes up by one column and down by another needs it, since every index can be read backwards as a whole.

`migrator.status(db)` says which are made, and `ready(db)` is an error that names those that are not, for a program to ask before it starts. Both only read. A migration that was changed after it was made is `.edited`. `run` goes on in spite of it, since the change was made. With `wisp_cli`, the commands `migrate:status` and `check` say all this.

### While people work

Something that only adds a table or an optional column disturbs nobody. The rest can stop a site in three ways.

**It waits for a table that is in use, and everybody who comes later waits behind it.** So a migration gives up after 5 seconds, lets them pass for as long and tries again, ten times in all. `migrator.waitingForLocks(time.Duration.seconds(2), tries: 30)` changes that. SQLite has one lock for the whole file, and waits for it in each try as long as `PRAGMA busy_timeout` says, 5 seconds unless you change it.

**It reads a long table while nobody may write.** Build an index beside the people who write:

```finch,ignore
wisp_orm.Migration.online("2027_01_10_by_place", .addIndex("sightings", wisp_orm.Index.on(["place", "seen"])))
```

- It is one step, outside a transaction: `.addIndex`, `.dropIndex` or `.run`. If it fails, for instance because two rows have the same value in a unique index, nothing is left of it. Repair the rows and migrate again. The same after a crash.
- Your own SQL goes in too, such as `.run("ALTER TABLE birds VALIDATE CONSTRAINT heavy", [])`. It must do no harm when it is run twice.
- PostgreSQL says `CONCURRENTLY`. It waits for every transaction that is open, without a limit, and holds up nobody meanwhile. It needs a direct connection, not PgBouncer in transaction mode. On MySQL the limit above holds, since people do wait there while it begins and ends.
- An index can take long, and other servers wait until it is there. So for a large database, migrate before the servers start.

`migrate:sql`, or `migrator.sqlOfWaiting(db)`, prints what would be sent now, with a remark where it hurts:

```text
-- 7_flocks
-- careful: nobody can write to birds until the index is built. Migration.online avoids that
CREATE INDEX "birds_flock_index" ON "birds" ("flock");
-- careful: servers of the last version still ask for birds.place
ALTER TABLE "birds" RENAME COLUMN "place" TO "spot";
```

It knows nothing about SQL of your own in `.run`.

**It removes what servers of the last version still use.** During a release, old and new servers share the database. **A migration may remove only what the release before it no longer used.**

| To | Releases |
| --- | --- |
| Add a column that is optional or has a default | One. First the migration, then the servers |
| Drop a column | Two. The first stops using it, the second drops it |
| Rename a column, or change its type | Three, and then drop the old one |

To rename:

1. Add the new column as optional. The program writes both and reads the old one. When no older server is left, fill the new column.
2. The program reads the new one and still writes both, because servers of the first release read the old one.
3. The program uses only the new one. The old one must allow null before that, or inserts fail.
4. Drop the old one with the release after.

Reading "the new one, or the old one if it is null" does not save a release: it can show an old value. If the site may be away for a minute, stop the servers and use `.renameColumn`.

**To fill a column of a large table**, write a function and a command for it. In a migration, one `UPDATE` would hold every row until its end:

```finch,ignore
func fillGrams<DB: sql.SqlExecutor>(_ db: DB) -> Result<Void, sql.SqlError> {
    Bird.query().filter(Bird.grams.isMissing()).each(db, size: 1_000) { birds in
        let ids = birds.map { bird in bird.id }
        _ = Bird.query().filter(Bird.id.among(ids)).update(db, [Bird.grams.sql("kilos * 1000")])?
        tasks.sleep(time.Duration.milliseconds(20))
        return .ok(())
    }
}
```

Each part is a transaction of its own, and the filter says what is left, so after a failure it goes on where it stopped.

## Models and tables

The struct and the migrations are two texts, and nothing else compares them. Name each model once, and one test finds every difference:

```finch,ignore
pub func tables() -> [any wisp_orm.Expecting] {
    [Bird.expected().secret(Bird.ringHash).unique(Bird.byName()), Nest.expected(), nests(), tags()]
}

@Test
func theModelsFitTheTables() {
    #expect(migrated().andThen { db in wisp_orm.differences(db, birds.tables()) } == .ok([]))
}
```

- `unique` names a key that `upsert` or `insertUnlessTaken` uses. Without a unique index, MySQL adds a second row and says nothing.
- A `HasMany` or `ManyToMany` in the list is asked for its index and for the table it points at.
- Each `Difference` prints as a line, such as `birds.weight holds bigint, but its field is a real number`. On PostgreSQL and MySQL that column would save 9.5 as 10, and the test finds it on SQLite too.
- A column that no field knows is a difference only if every insert would fail for it. A Boolean in a whole-number column is none on SQLite and MySQL.
- **It does not see** lengths, types that this package never makes, such as `jsonb`, or a `Column` that no list here names. It reads no rows.
- **Rows that are there already** are not looked at. If an enum loses a case, its rows cannot be read any more. On a copy of the real data, `Bird.query().each(db, size: 500) { _ in .ok(()) }` reads every row and names the first that does not fit. Renaming a case needs an `UPDATE` in a migration.
- `wisp_queue.tables()`, `wisp_sessions.tables()`, `wisp_tickets.tables()` and `wisp_once.tables()` are for the same list.

## When a value is taken

Two people can choose the same name at the same moment, so asking first is not enough. Let the unique index decide, and say which field it was about:

```finch,ignore
let saved = account.insert(db).unlessTaken([Account.byName().taken(), Account.byMail().taken()]).orAbort()?
let account = saved.orAbort()?      // 422, with "is taken" at the field `name` or `mail`
```

- **There are two errors.** The inner one, a `wisp_input.Refused`, is for whoever filled in the form. The outer one is every other error. For a page with a form, `form.refused(by: refused)` shows it again with the message beside the field.
- It works on the result of every statement that writes. **In a transaction, put it around the whole**, as in `sql.withTransaction(db) { tx in … }.unlessTaken([…])`. Inside, the refusal would no longer be an error, and what was written before would be saved. For a part that you can do without, put it around a block inside: `sql.withTransaction(tx) { part in … }.unlessTaken([…])`.
- `taken(field: "nick")` is for a form that calls it something else, and `taken(as: Problem.of("name-in-use", "belongs to somebody else"))` for other words, which need a code of their own.
- **It never guesses.** An index that you do not list stays a 409, as does a broken reference. MySQL does not say which index stopped an `upsert`, other than the one in `conflict`, so that stays a 409 too.
- PostgreSQL and MySQL tell only the name of the index. Those that this package makes are known. For another one, write `Key<Seat, String>.of(Seat.owner).index("one_seat_each")`, and `differences` checks that name if the key is in `unique`.

`insertUnlessTaken` answers another question: it is no error if the row is there already.

## In a wisp handler

`sql.SqlError` is an `AbortError`, so `.orAbort()?` works on every result here. A broken constraint is answered with 409, unless [`unlessTaken`](#when-a-value-is-taken) names the field. A conflict with another transaction (`.tryAgain`) or a lock that did not become free (`.lockTimeout`) is a 503, so the client may send the request again. What the database said never reaches the client.

## Times

| You mean | Field | Kind | Saved as |
| --- | --- | --- | --- |
| When something happened, or will end | `datetime.Instant` | `.instant` | `2026-12-24T10:00:00.500000000Z` |
| A day, such as a birthday | `datetime.CivilDate` | `.civilDate` | `2026-12-24` |
| A time of day, such as an opening hour | `datetime.CivilTime` | `.civilTime` | `10:00:00`, or `10:00:00.5` |
| What a clock on the wall shows | `datetime.CivilDateTime` | `.civilDateTime` | `2026-12-24T10:00:00` |

```finch,ignore
struct Bird: Encode, Decode { let id: Uuid = .unset; let name: String; let seen: datetime.Instant }

Table.new("birds").id(.uuid).column("name", .string(100)).column("seen", .instant).index(["seen", "id"])
Bird.query().filter(Bird.seen.below(noon)).sorted(by: Bird.seen.ascending())
```

- **All are text that sorts correctly**, on every database, and what is read equals what was saved. An `Instant` has always nine digits. The databases' own types have six at most, and depend on the time zone of the session.
- **An `Instant` has no time zone.** Convert it when you show it: `bird.seen.inZone(zone)`. For a meeting that stays at nine o'clock when the clocks change, save a `CivilDateTime`, and the name of the zone in another column. Do not sort by a `Zoned`, whose text begins with the local time.
- **Nothing sets a time by itself.** Ask a `datetime.Clock` once for each request and pass the answer on, so that all its rows agree and a test can choose the time. `Bird.changedAt.raised(to: now)` keeps the later time if a server's clock is behind.
- **In SQL of your own**, pass a time as `wisp_orm.saved(time)?`, or it may not equal the one that is saved. A `defaults(to:)` of an `.instant` needs all nine digits as well. For the database's own functions, write `unixepoch(seen)` on SQLite and `seen::timestamptz` on PostgreSQL.
- **An `Instant` before the year 0** is an error, since its minus sign would turn the order around. A day before that year can be saved, but does not sort.

Rows from before 24 December 2026 can have fewer digits. They are read as ever, but have to be rewritten once before they compare correctly. This works on all three databases:

```sql
UPDATE birds SET seen = CONCAT(SUBSTR(seen, 1, 19), '.',
    SUBSTR(CONCAT(REPLACE(SUBSTR(seen, 21), 'Z', ''), '000000000'), 1, 9), 'Z') WHERE LENGTH(seen) < 30
```

## All or nothing

`insertAll`, `upsertAll`, `attach`, `detach` and `ManyToMany.set` do all of their work or none, also in a transaction of yours. What needs more than one statement is a `sql.withTransaction` of its own, and inside another that is a savepoint. So you may pass the error on and undo everything, or go on without that part. Of several `set` for one record at once, the last one counts.

**After a single statement has failed, PostgreSQL refuses the rest of your transaction.** One statement gets no savepoint by itself, since that costs two more. If you want to go on after an error, put it in a block: `sql.withTransaction(tx) { part in bird.insert(part) }`. Keep such blocks out of long loops, because PostgreSQL becomes slow with more than 64 in one transaction.

**A deadlock is nobody's mistake, and doing it all again usually works.** `sql.withTransaction(db, attempts: 3) { tx in … }` does that after a `.tryAgain`. Everything in the block can then happen more than once, so send mail after it, or push a job in it. In a block inside, MySQL ends your whole transaction after a deadlock and PostgreSQL only that block.

In a test, `sql.withRollback(db) { tx in … }` undoes all that was done with `tx`, including transactions of the code under test.

A migration is a transaction of its own, so `Migrator.run` and `rollBack` refuse to work inside one.

## Limits

- The tests always run against SQLite. `tests/databases.finch` says how to run the same checks against PostgreSQL and MySQL. They pass on PostgreSQL 17 and MySQL 8.4.
- Without TLS, Finch's MySQL driver logs in with a password only on this machine, or if the server has seen that password since it started.
- `upsert` never writes over a row that only another unique index brought up. That is a `.constraint` error, also on MySQL, which cannot be told the index.
- A relation needs a key of one column. For others, use `Sql`.
- A key of four or more columns is written `Key<Seat, (Int, Int, String)>.of(a, b, c).and(d)`, and its value is `((a, b, c), d)`. `finch lint` warns of a tuple of three (L0004). `Key<Seat, (Int, Int)>.of(a, b).and(c)` avoids that.
- A sum of integers that is too large for an `Int` is an error.
- A `[UInt8]` field would be stored as a JSON list. Read and write large binary values with `sql`.
- SQLite checks references only on connections with `PRAGMA foreign_keys = ON`. `sqlite.openPool` sets that for a file. For `:memory:`, and with `sqlite.open`, you have to.
- A struct whose `decode` is written by hand has to write `visitFields` as well, or a model its `columns()`. The error says so. If the list of a model forgets a field, reading is an error too.
- A migration on SQLite cannot turn foreign keys off, so `.run("PRAGMA foreign_keys …")` is refused. To change a column, add a new one, copy, drop the old one and rename.
- `startsWith` reads the whole table on SQLite and PostgreSQL unless it has an index of its own, see [Migrations](#migrations).

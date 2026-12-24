# RFC 0001: Bounded queries, typed columns, one struct

- Package: `wisp_orm`
- Date: 2026-12-22
- Status: built. Where it came out otherwise than first proposed, the text says so. Since 24 December 2026 columns are constants, `Bird.weight` instead of `Bird.weight()`

## Summary

The next version of `wisp_orm` changes five things.

1. **A query says how much it reads.** `.limit(50)` and `.atMost(1_000)` give a `Bounded`, which has `fetch`. To read everything, write `fetchAll`. A `Cursor` says where a list goes on, in any order.
2. **Columns are typed values.** `Bird.weight().below(20.0)` replaces `"weight", .less, 20.0`. The compiler refuses a wrong name, a wrong type and a column of another model.
3. **Keys may have several columns**, and an upsert may keep the row that is there: `keep: Winner.greatest(stamp).and(node)`.
4. **One struct is the row, the value and, where that is safe, the reply.** `only<BirdLine>()` reads fewer columns, `Sql<Member>` reads hand-written SQL, `Input<Bird>` takes what a client may set, and a secret column is not part of the model, so it cannot become JSON. No case needs a mapping written by hand.
5. **The number of statements is a promise**, listed in one table below. `Meter` turns a query inside a loop into an error.

There are no joins in the builder, no lazy loading, no sessions and no change tracking. Those stay out.

## Motivation

Every part of this is judged by four goals.

1. **Thin.** Close to SQL, little machinery, easy to leave for plain `sql`.
2. **Hard to misuse.** A mistake is a compile error where Finch can do that, else an error before anything is sent. It is never silent.
3. **Hard to make super-linear by accident.** That covers N+1 queries, join fan-out, `OFFSET` through a whole table, a write for each row, fetches without an end, missing indexes, and quadratic work in memory.
4. **No DTOs.** Nobody should write a second struct only to please the library, and nobody should ever write the code that copies fields between two.

### What the current version does well

- A model is a plain value. It has no connection, so reading a field can never send a query. Lazy loading, the usual source of N+1, does not exist here.
- Relations are loaded for a whole list, with separate queries. Several to-many relations cost their sum, never their product.
- Loading relations is linear. I measured `HasMany.load` for one record with 5,000 to 40,000 children: 25, 51, 102 and 201 ms. Building statements, `distinct` and `inBatches` are linear as well.

### What it gets wrong today

Each of these was run, except where noted. **Steps 1 and 2 of the plan are done since**, which repaired the first eight rows of this table. The last three wait for step 4. The line numbers are from before.

| Where | What happens |
| --- | --- |
| `relations.finch:174` | `ManyToMany.set` looks up each old pair with `wanted.contains`, which is quadratic. Setting the same pairs again took 13 ms for 1,002, 79 for 3,002, 392 for 7,002 and 1,692 for 15,002. It also sends all pairs again, not just the new ones |
| `ask.finch:100` | `each` drops a limit, an offset and an order without a word. `Bird.query().limit(3).each(db)` went through all 15,002 rows |
| `ask.finch:90` | `after` drops the order and the offset |
| `ask.finch:59`, `ask.finch:164` | `exists`, `sum`, `least` and `most` ignore a limit and an offset. `skipping(1_000_000).exists(db)` is true for a small table |
| `relations.finch:57`, `filter.finch:112` | `.neither([nests.having(...)])` finds **nobody** as soon as one nest has no bird, because `NOT IN` with a null is never true |
| `filter.finch:64` | `.filter("weight", .less, nil)` is accepted and never matches |
| `model.finch:185` | On MySQL, `upsert(conflict:)` ignores `conflict`. `ON DUPLICATE KEY UPDATE` fires for any unique index, so it can overwrite another row. Shown with the same SQL on MySQL 8.4 |
| `model.finch:82` | `insertAll` starts a new statement when the columns change. Six rows that alternate between having a key and not needed six statements, so a mixed list costs one for each row |
| `ask.finch:76-84` | `page` allows an offset of 10^12. If the page number comes from a client, a client can ask for a scan of the whole table |
| `ask.finch:32` | `fetch` has no bound at all |
| `ask.finch:146` | `Bird.query().delete(db)` deletes every row. A forgotten filter, or a `when` whose value is nil, does the same (read, not run) |

### What programs need and cannot say

The hand-written SQL of `folio` is evidence, not a customer.

- `facts.finch:96` and `store.finch:210` need an upsert that keeps the newer or the older row, in one statement. `upsert` always overwrites.
- `facts (kind, key)` and `grants (document, account)` have two key columns, and `operations` has three. `Model.key()` names one.
- `store.finch:158` needs `MAX(changed, ?)`. `Change` can set or add.
- `sharing.finch:80` and `:90` join tables. One uses `UNION ALL`, the other a `LEFT JOIN` with a `CASE`. `replication.finch:151` uses a window function.

## Guide-level explanation

### A model

```finch,ignore
struct Bird: Encode, Decode, Equatable, Debug {
    let id: Int = 0
    let ownerId: Int
    let commonName: String
    let weight: Float64? = nil
    let notes: String = ""
}

impl wisp_orm.Model for Bird {
    static func table() -> String { "birds" }
    static func key() -> wisp_orm.Key<Bird, Int> { wisp_orm.Key.generated(Bird.id()) }
}

impl Bird {
    static func id() -> wisp_orm.Column<Bird, Int> { wisp_orm.Column.named("id") }
    static func ownerId() -> wisp_orm.Column<Bird, Int> { wisp_orm.Column.named("owner_id") }
    static func commonName() -> wisp_orm.Column<Bird, String> { wisp_orm.Column.named("common_name") }
    static func weight() -> wisp_orm.OptionalColumn<Bird, Float64> { wisp_orm.OptionalColumn.named("weight") }
}
```

A static function may have the name of a field. `bird.weight` is the value and `Bird.weight()` is the column. Declare the columns you filter, sort or change. The others, such as `notes` here, need no line. This is the price of typed columns: one line for each, with the name in it once.

`generated` says that the database makes the key. Only then does `insert` leave out an id that is 0 or null. In any other key, 0 is a value.

An earlier version of this proposal refused to `save` or `delete` a record that still has 0, before anything is sent. That was wrong: a table can hold a row with the key 0, and it has to be possible to change and delete it. For a new record nothing is lost. No row has its key, so `save` is an error and `delete` answers with false.

### Asking

```finch,ignore
let light = Bird.query()
    .filter(Bird.weight().below(20.0))
    .sorted(by: Bird.commonName().ascending())

let some = light.limit(50).fetch(db)?      // the first 50
let all = light.atMost(1_000).fetch(db)?   // all, or an error if there are more
light.each(db, size: 500) { birds in ... }?   // any number, in batches
```

`limit` cuts and `atMost` refuses. Choose `atMost` when leaving rows out would be a mistake. Without either there is no `fetch`, only `fetchAll`, which reads every row:

```text
error[E0358]: type `Query<Bird>` has no method `fetch(_:)`
```

An earlier version of this proposal had no way to read everything. That was too strict: many tables stay small. The name says what it does, and is easy to find in review.

A `Bounded` in turn has no `update`, `delete`, `each`, `count` or `selecting`. Today those are runtime errors, or are silently wrong.

### Going on where a list stopped

```finch,ignore
let birds = Bird.query().sorted(by: Bird.commonName().descending())
let first = birds.part(db, after: nil, size: 50)?          // first.items, first.next
let second = birds.part(db, after: first.next, size: 50)?

// In a handler
let from = birds.cursor(req.query("after")).mapError { e in Abort.badRequest(f"{e}") }?
return wisp.json(birds.part(db, after: from, size: 50).orAbort()?)
```

`next` is nil at the end. The cursor is a short text, so it can go to a browser and come back. Nothing stays open in between. Rows that are added or deleted meanwhile do not shift the rest, and page 1,000 costs what page 1 does.

### Three endpoints, before and after

A list, a create and a partial update of birds. Lists leave out `notes`. A client may set the name and the weight, and never the owner.

**Today** this takes three more structs and a conversion for each endpoint. Two of the structs are shown. `BirdPatch` has to tell "not sent" from "null", so its `Decode` is written by hand.

```finch,ignore
struct BirdReply: Encode { let id: Int; let commonName: String }
struct NewBird: Decode { let commonName: String; let weight: Float64? = nil }

// list
return wisp.json(birds.map { bird in BirdReply(id: bird.id, commonName: bird.commonName) })
// create
let sent: NewBird = req.json()?
let bird = Bird(ownerId: me, commonName: sent.commonName, weight: sent.weight).insert(db).orAbort()?
// partial update, once for each field
if case let .present(name) = sent.commonName { changes = changes.appending(Change.set("common_name", name)) }
```

**After**, there is one more struct, and no conversion.

```finch,ignore
struct BirdLine: Encode, Decode { let id: Int; let commonName: String }

func list<DB: sql.SqlExecutor>(_ db: DB, _ me: Int) -> wisp.Reply {
    let lines = Bird.query()
        .filter(Bird.ownerId().equals(me))
        .sorted(by: Bird.commonName().ascending())
        .only<BirdLine>()
        .limit(50)
        .fetch(db).orAbort()?
    return wisp.json(lines)
}

func create<DB: sql.SqlExecutor>(_ db: DB, _ me: Int, _ req: wisp.Request) -> wisp.Reply {
    let bird = wisp_orm.Input<Bird>.read(req.text()?)
        .take(Bird.commonName())
        .take(Bird.weight())
        .record(with: [Bird.ownerId().to(me)]).orAbort()?
    return wisp.json(bird.insert(db).orAbort()?, status: 201)
}

func patch<DB: sql.SqlExecutor>(_ db: DB, _ me: Int, _ id: Int, _ req: wisp.Request) -> wisp.Reply {
    let changes = wisp_orm.Input<Bird>.read(req.text()?)
        .take(Bird.commonName())
        .take(Bird.weight())
        .changes().orAbort()?
    let mine = Bird.query().filter(Bird.id().equals(id)).filter(Bird.ownerId().equals(me))
    let count = mine.update(db, changes).orAbort()?
    if count == 0 && !(mine.exists(db).orAbort()?) { return .err(wisp.Abort.notFound("bird")) }
    return wisp.json(["changed": count])
}
```

| | Structs besides `Bird` | Fields copied by hand |
| --- | --- | --- |
| Today | 3, one with a hand-written `Decode` | 6 |
| After | 1, or 0 if the list may show whole birds | 0 |

The last check in `patch` is there because a body `{}` changes nothing.

### When is a second struct right?

One struct for everything is how password hashes leak and how clients make themselves administrators. So a second struct is sometimes right. It should then cost its declaration and nothing else.

| Case | Answer | Second struct? |
| --- | --- | --- |
| A new row has no key yet | `id: Int = 0` with `Key.generated`. `insert` answers with the saved record | No |
| Partial update, PATCH | `Input<Bird>` and `changes()`. Null and "not sent" stay apart | No |
| A client must not set every field | `Input<Bird>` and `take`. Any other field in the body is an error that names it | No |
| Only some columns | `.only<BirdLine>()`, checked before anything is sent | Declared only |
| Joined or counted results | `Sql<Member>`, read by column name | Declared only |
| A parent with its children | `struct BirdPage: Encode { let bird: Bird; let nests: [Nest] }`. It holds models and copies no field | Declared only |
| A column that must never reach a client | A `SecretColumn`, which is not a field of the model. Read it into a struct of its own | Declared only, for the one place that reads it |
| JSON whose names or shape differ | A projection. In `Sql<Row>`, `AS` renames. `only` cannot rename | Declared only |

**What must stay true for this to work.** A model stays a plain struct with `Encode` and `Decode` made by the compiler. It never holds a connection, a loaded relation or a flag that it was changed. The library never requires a base type or an annotation on a field. The day a model needs one of these, it stops being the domain value, and DTOs come back.

### Secrets

A secret is a column, but not a field of the model. The type for its value is `mem.Secret`, from Finch's standard library. It has no `Encode` and no `Display`, so writing it to JSON or into text does not compile.

```finch,ignore
struct Account: Encode, Decode { let id: Int = 0; let name: String }

impl Account {
    static func passwordHash() -> wisp_orm.SecretColumn<Account, String> { wisp_orm.SecretColumn.named("password_hash") }
}

// Create, and change later
let ada = Account(name: "ada").insert(db, with: [Account.passwordHash().to(mem.Secret(hashed))])?
_ = Account.query().filter(Account.id().equals(ada.id)).update(db, [Account.passwordHash().to(mem.Secret(newer))])?

// The one place that reads it
struct Login: Decode { let id: Int; let passwordHash: mem.Secret<String> }
let login = Account.query().filter(Account.name().equals(name))
    .only<Login>().revealing(Account.passwordHash()).limit(1).fetch(db)?
```

`Account` can now be the reply as it is: the hash is not in it. `save` leaves the column alone. A search for `revealing` and `expose` finds every place that reads it.

### Relations

```finch,ignore
let nests = wisp_orm.HasMany<Bird, Nest>.by(Nest.birdId())
let found = nests.load(db, for: birds, atMost: 5_000)?   // one statement for up to 500 birds
let counts = nests.count(db, for: birds)?                // the same, only numbers
for bird in birds { print(f"{found.of(bird).count} of {counts.of(bird)}") }
```

The foreign key must have the type of the key it points at. A text column here does not compile.

### Several key columns, and keeping the newer row

```finch,ignore
impl wisp_orm.Model for Fact {
    static func table() -> String { "facts" }
    static func key() -> wisp_orm.Key<Fact, (String, String)> { wisp_orm.Key.of(Fact.kind(), Fact.name()) }
}

let fact = Fact.find(db, ("grid", "a4"))?
let isNews = arrived.upsert(db, conflict: Fact.key(), keep: Winner.greatest(Fact.stamp()).and(Fact.node()))?
```

`isNews` is false when the row that is there was as new or newer. That is decided inside one statement.

### Leaving

```finch,ignore
struct Member: Encode, Decode { let id: Int; let displayName: String; let role: Role }

let members = wisp_orm.Sql<Member>.of("""
    SELECT p.id, p.display_name, g.role FROM grants g JOIN people p ON p.id = g.person WHERE g.doc = ?
    """, [.int(doc)]).atMost(500).fetch(db)?
```

This takes the same `db`, which may be what `sql.withTransaction` passes to its block. Everything in the package and everything in `sql` can be mixed in one transaction.

### Finding a query in a loop

```finch,ignore
let meter = wisp_orm.Meter.over(db, repeats: 10)
let page = birdsPage(meter)?
#expect(meter.count() == 3)
```

`Meter` passes everything on and counts. If the same statement text is sent an eleventh time, that is an error with the text in it. Use it in tests, or give each request its own. Batches of one operation repeat their text too, so 5,001 records in `insertAll` would be refused here. Without `repeats` it only counts. BEGIN, COMMIT and ROLLBACK are never counted or refused, since a refused ROLLBACK would leave the transaction open.

## Reference-level explanation

### Columns

```finch,ignore
pub struct Column<M, V: Encode & Decode>: Equatable, Debug { let ref: Ref }          // a name and a kind
pub struct OptionalColumn<M, V: Encode & Decode>: Equatable, Debug { let ref: Ref }

pub trait Named {
    associatedtype Owner
    associatedtype Base: Encode & Decode     // V, for an optional column too
    func base() -> Column<Self.Owner, Self.Base>
    // equals, below, atMost, above, atLeast, among, within, ascending, descending
}

pub enum Filter<M>: Equatable, Debug {
    case test(Test)      // what the methods of a column make
    case every([Filter<M>])
    case either([Filter<M>])
    case neither([Filter<M>])
    case raw(String, [sql.SqlValue])
}
```

- `Named` holds what both can do. `to` is on each type, since only one of them takes nil. `differs` finds rows without a value too, written as `(c <> ? OR c IS NULL)`. For a column that has none, MySQL makes the same plan of that as of `c <> ?`. No comparison takes nil.
- `OptionalColumn` adds `isMissing` and `isPresent`, and its `to` accepts nil.
- A column of `String` adds `contains`, `startsWith` and `endsWith`, optional or not. One of a number adds `plus`, and only such a column can be given to `sum`. A number type of your own joins with `impl wisp_orm.Amount for Cents {}`. It has to be saved as a number: adding to JSON is refused, since SQLite takes a record for 0 and the number was lost.
- `within` takes a `Selection<V>`, one column of the rows that another query finds. The two columns must have the same type.
- `Filter` is an enum, so conditions are combined as `.either([a, b])`. The methods of `Query` need no variants for that. Inside, it becomes a `Condition` without a model, because one query may hold a selection of another model.
- The type `Column` of migrations is now `NewColumn`. The two would have had one name. It stays untyped, because a migration describes the table of its day and must not change with the struct.
- A value is turned into a cell by the same code that writes rows, so an enum column can be compared with `.equals(.plain)`.
- `Filter<M>`, `Order<M>` and `Change<M>` carry the model, so they cannot be used on another.

**What the compiler cannot see** is whether `named("nmae")` or its type matches the struct. This is checked when a statement is written, with the kind of value too. The decoder that lists the columns also notes what each field asks for: an integer, text, a real number and so on. `Column.named` asks its `V` the same question. A mismatch is an error before anything is sent. A wrong name is therefore written in one place, and the first use finds it.

The check refuses only what is saved in another way. An enum is saved as text, so a column of it may be declared as `Column<Bird, String>` and searched. A struct that is written as an integer fits an integer field. Numbers of two sorts and Booleans fit each other, since databases compare and add them up. Nulls are not compared: a type may read null as a value of its own, and nothing tells it from an optional. The price is that two different enums look the same, and that a list or a dictionary has no kind and is not compared.

**Names from a client**, such as a sort order: `Bird.order(named: text, among: [Bird.name().ascending()])` gives an `Order<Bird>?`, which is nil for a name that is not listed. The first version took any column of the model. But a cursor holds the values that a list is sorted by, so a client could read a column that is not shown.

### Bounded queries

```finch,ignore
pub struct Only<M: Model, Row: Decode>: Equatable, Debug { ... }
pub struct Bounded<M: Model, Row: Decode>: Equatable, Debug { ... }

impl<M: Model> Query<M> {
    pub func only<Row: Decode>() -> Only<M, Row>
    pub func limit(_ count: Int) -> Bounded<M, M>
    pub func atMost(_ count: Int) -> Bounded<M, M>
}
// `Only` has limit, atMost, fetchAll, page and part as well, for `Row`.
impl<M: Model, Row: Decode> Bounded<M, Row> {
    pub func skipping(_ count: Int) -> Bounded<M, Row>
    pub func fetch<DB: sql.SqlExecutor>(_ db: DB) -> Result<[Row], sql.SqlError>
}
```

`only` comes before the limit. An earlier version of this proposal had it after, where `page`, `part` and `fetchAll` could not use it.

`atMost(n)` sends `LIMIT n + 1` and answers with an error if it gets that many. It is a `.syntax` that names the table and the number, since the text of `.unexpectedRowCount` is "expected exactly one row". It never holds more than `n + 1` rows.

`only` lists the fields of `Other` the way models are listed today. One that is no column of `M` gives `.columnNotFound("birds.nmae")` before anything is sent. A field of `Other` that is a required enum cannot be listed (`cells.finch:187`), and the error says to give it a default.

`first`, `find`, `exists`, `count`, `sum` and the like stay on `Query`, and need no number because they answer with one row.

### Going through many rows

- `each(db, size:)` goes by key, `size` at a time, on a `Query` that has no order. An order is an error, since it would be ignored.
- `after(db, lastId, limit:)` is gone. `part` goes on in any order, and for a key that is already known there is `.filter(Bird.id().above(lastId)).sorted(by: Bird.id().ascending()).limit(50)`.
- `part(db, after:, size:)` on a `Query` gives a `Part<M, M>` with `items` and `next: Cursor<M>?`. It is the way to go on in any order. See below.
- `page(db, number:, size:)` stays, since people want page numbers, and has no end. An earlier version of this proposal refused to skip more than 10,000 rows. But PostgreSQL 17 skips those in 4 ms, and 100,000 of a million rows in about 90, so a list that works would have broken one day because its table grew. The last page of that million takes 0.9 s, which `part` avoids.

### Cursors

```finch,ignore
pub struct Cursor<M: Model>: Equatable, Debug { let token: String }   // text(), and a text in JSON
pub struct Part<M: Model, Row: Encode>: Encode { pub let items: [Row]; pub let next: Cursor<M>? }
```

- **It holds** the values of the last row that the list is sorted by, as base64url of JSON, and a digest of the table and the order. The names themselves are not in it. The key is added to every order, so no two rows are tied and none is skipped or sent twice.
- **A cursor of another model does not compile.** For a text from a client, `query.cursor(text)` answers with a `BadCursor` if it is damaged or belongs to another order. That is the client's mistake and not the database's, so it is an error of its own.
- **Columns that may be null are allowed.** PostgreSQL sorts null as the greatest value and the others as the least, so the branches below depend on the database. A column that may be null gets one more branch. An earlier version of this proposal refused such columns.
- **`part` reads `size + 1` rows**, to know whether there is a next one. With `only`, sort columns that `Row` lacks are read as well and dropped. Their values are in the cursor all the same.
- **It is not secret, and not a permission.** Anyone can decode it, so do not sort by what the reader may not see. Anyone can make one, but its values are only parameters, and the filters of the query still apply. The caller has to give the same filters again.
- It belongs to `Query` and not to `Bounded`, as `page` does, so `skipping` and `atMost` cannot be mixed with it. A row whose sort value changes between two parts can be seen twice or missed, as with any method that keeps nothing open.
- `each` goes by key only, because `body` may change what another order would sort by.

**The usual condition is a trap.** `weight <= ? AND (weight < ? OR (name > ? ...))` is right, but an index only finds the start of the rows with that weight. The database then reads all rows of that weight again for each part. With many ties, going through the list is quadratic. So there is one short branch for each sort column, and an index finds the start of each:

```sql
SELECT * FROM (SELECT ... WHERE weight = ? AND name = ? AND id > ? ORDER BY weight DESC, name, id LIMIT 51) AS p1
UNION ALL
SELECT * FROM (SELECT ... WHERE weight = ? AND name > ? ORDER BY weight DESC, name, id LIMIT 51) AS p2
UNION ALL
SELECT * FROM (SELECT ... WHERE weight < ? ORDER BY weight DESC, name, id LIMIT 51) AS p3
ORDER BY weight DESC, name, id LIMIT 51
```

This is one text for all three databases, and directions may be mixed. Measured with an index on `(weight DESC, name, id)`:

| | Usual condition | Branches |
| --- | --- | --- |
| Rows read for 4, of 20,003: PostgreSQL 17 | 1,719 | 9 |
| The same, reads of the index: MySQL 8.4 | 1,719 | 12 |
| All of 10,000 / 20,000 / 40,000 rows, 50 at a time: SQLite | 7 / 27 / 83 ms | 7 / 14 / 26 ms |

As built, all of 10,000 / 20,000 / 40,000 rows, 50 at a time, with four different weights and a fifth without one: SQLite 31 / 57 / 113 ms, PostgreSQL 17 163 / 327 / 645 ms, MySQL 8.4 190 / 409 / 846 ms.

Without an index that begins with the sort columns, each part still sorts every matching row. The library cannot see that, so the documentation of `part` names the index to make. To read all of something in such an order, use `each` and sort in memory, or `atMost`. A loop over `part` would sort everything again each time.

### Conditions and null

`neither` is written as `(...) IS NOT TRUE` instead of `NOT (...)`, and a selection leaves out nulls:

```sql
WHERE ("birds"."id" IN (SELECT "nests"."bird_id" FROM "nests" WHERE "nests"."bird_id" IS NOT NULL)) IS NOT TRUE
```

`neither` then finds exactly the rows for which the condition does not hold, null or not. This is the same text on all three databases. `differs` on an `OptionalColumn` works the same way, so a bird without a weight differs from 5.

### Update and delete

`update` and `delete` on a query without any filter are errors before anything is sent. `Bird.query().everyRow().delete(db)` says it on purpose. `.filter(Bird.id().among([]))` counts as a filter and matches nothing.

Two new changes:

```finch,ignore
Document.changed().raised(to: at)     // and lowered(to:)
Document.title().sql("COALESCE(?, title)", [value])
```

```sql
UPDATE "documents" SET "changed" = CASE WHEN "changed" >= ? THEN "changed" ELSE ? END WHERE "documents"."id" = ?
```

Written this way round, a row without a value gets the new one. So it works on an `OptionalColumn` too. The first draft had `<`, which left null as it was, and allowed only a `Column` for that reason.

`CASE` is used because SQLite calls the function `MAX` and the others `GREATEST`. `COALESCE(?, title)` with a value that may be nil needs neither: leave the change out when there is nothing to set. `sql` is for the rest, like `Filter.raw`.

### Keys

```finch,ignore
pub struct Key<M, K>: Equatable, Debug { let refs: [Ref]; let isGenerated: Bool }
// Key.generated(Bird.id())   Key.of(a)   Key.of(a, b)   Key.of(a, b, c)   Key<M, (A, B, C)>.of(a, b, c).and(d)

// Numbers, String, Bool, dates and times, and tuples of two or three. For others,
// `saved(self)` answers with what a row holds, so the two cannot differ.
pub trait KeyValue { func keyValues() -> Result<[sql.SqlValue], sql.SqlError> }

pub trait Model: Encode & Decode {
    associatedtype Id: KeyValue
    static func table() -> String
    static func key() -> Key<Self, Self.Id>
    ...
}
```

`key()` has no default any more, because Finch has no defaults for associated types. That is one more line for each model. It also ends a guess: before, any key that was 0 was taken for "not set".

Relations need a key of one column. `HasMany` on a model with a pair as its key does not compile, since no column has a tuple as its type. `ManyToMany` names its columns as strings, because its table of pairs has no model, so there such a key is an error before anything is sent. Use `Sql<Row>` instead.

### Upsert

`upsert(db, conflict: Key) -> Result<Void, _>`, and with `keep: Winner` it answers with a `Bool`, whether the record was saved. `Winner.greatest` and `least` take a column, and `and` adds more, compared in order. They must be `Column`, because a comparison with null would silently keep the old row. With `with:`, both save columns that the model lacks. A key may be on a nullable unique column, as in `Key.of(Entry.onlyOne())`.

Finch infers the types of a `Key` only from a result type that is written out. So `conflict: Key.of(Bird.name())` does not compile. Give the key a name beside the columns, `static func byName() -> Key<Bird, String> { Key.of(Bird.name()) }`, or write `Key<Bird, String>.of(Bird.name())`.

```sql
-- SQLite, PostgreSQL
INSERT INTO "facts" (...) VALUES (?, ?, ?, ?, ?)
ON CONFLICT ("kind", "name") DO UPDATE SET "value" = excluded."value", "stamp" = excluded."stamp", "node" = excluded."node"
WHERE (excluded."stamp", excluded."node") > ("facts"."stamp", "facts"."node")
```

MySQL has neither a conflict target nor a `WHERE` here. So each assignment gets the condition, and the first one makes sure that it is the right row:

```sql
INSERT INTO `facts` (...) VALUES (?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE
  `kind`  = IF(<same>, IF(<wins>, `kind`, IF(LAST_INSERT_ID(4611686018427387904) = 0, `kind`, `kind`)),
                       IF(EXP(710 + (`kind` IS NULL)) > 0, `kind`, `kind`)),
  `value` = IF(<wins>, VALUES(`value`), `value`),
  `node`  = IF(<wins>, VALUES(`node`),  `node`),
  `stamp` = IF(<wins>, VALUES(`stamp`), `stamp`)
-- <same>: `kind` = VALUES(`kind`) AND `name` = VALUES(`name`)
-- <wins>: (VALUES(`stamp`), VALUES(`node`)) > (`stamp`, `node`)
```

- **It is atomic.** It is one statement, and the row is locked while it runs. Four tasks sending 1,000 upserts to one row left the newest there, on all three databases.
- **The order of assignments matters.** MySQL makes them from left to right, and later ones see earlier results. The compared columns come last and in reverse. Then, whenever `<wins>` turns false half way, the columns that are left are equal already.
- **A clash on another unique index is an error, and nothing is written.** `EXP(710)` is too large for a number, so MySQL stops there and undoes the statement. It is only worked out for a row that is not the same, since it has a column in it. The answer is `.constraint`, and a transaction goes on. The first version looked at the number of changed rows and needed a second and a third statement.
- **`LAST_INSERT_ID(n)` says that the old row won.** The driver reports 1 row for that as well as for a new one, but also passes on this number.
- MariaDB 11 takes the same `EXP` guard. The rest of the package was not tried there.
- `VALUES()` is deprecated in MySQL in favour of a row alias. It works in 8.4 and is what the package uses now. Changing to the alias is a separate decision, since I did not check MariaDB.

`upsertAll(db, records, conflict:, keep:)` puts many rows in a statement. PostgreSQL refuses two records with the same conflict values in one statement ("cannot affect row a second time"), while SQLite takes the last one. The first draft made that an error. Instead the second of each goes into a later statement, so they are saved one after another as they were given. Records without a value there are never the same.

### Projections and hand-written SQL

`Sql<Row>.of(text, params)` has `fetchAll`, which sends the text as it is, and `atMost(n).fetch`, which sends it with `LIMIT n + 1` on a line of its own. A text that has its own `LIMIT`, or ends in a semicolon, is a syntax error and not a silent change. I tried both on SQLite, as well as a text that ends in a comment, which works. Columns are matched by name after they arrive. They are compared even if no row came back, so a test on an empty table finds a wrong name. That includes fields that are optional or have a default, which would otherwise be nil or the default without a word. Two columns with the name of one field are an error.

### Input

```finch,ignore
impl<M: Model> Input<M> {
    pub static func read(_ body: String, ignoringUnknownKeys: Bool = false) -> Input<M>
    pub func take<C: Named>(_ column: C) -> Input<M> where C.Owner == M
    pub func changes() -> Result<[Change<M>], JsonError>
    pub func record(with own: [Change<M>] = []) -> Result<M, JsonError>
}
```

- `take` finds `commonName` in the body for the column `common_name`, and reads it as the column's type. A wrong type, or null for a `Column`, is `.invalidValue("commonName")`.
- A field that was sent and not taken is `.unknownKey("ownerId")`. Ecto ignores such fields. Here it is loud, as Finch's own `json.decode` is, and `ignoringUnknownKeys` turns it off in the same way.
- `record` fills the rest from the defaults of the struct. What has none and was not sent is `.missingKey`.
- Errors are `JsonError`, which `wisp` already answers with 422 and the field's name. `wisp_orm` does not need `wisp` for that.
- It says only whether a value has the right type. Rules such as "at most 100 characters" are the program's, on the finished record.

### Secret columns

`SecretColumn<M, V>` has `to`, which takes a `mem.Secret<V>`, and `cleared`, which sets null. It has no order and no comparisons but `equals`. The first draft had none at all, but a session is found by the hash of its token. `equals` tells nothing to somebody who does not know the value already. `insert`, `upsert` and `insertUnlessTaken` take `with:` for columns the model lacks. It takes any other column too, and then counts more than the record.

`only<Row>().revealing(column)` allows this column besides those of the model, and may be repeated. Without it, a `Row` that names the column fails with `.columnNotFound` before anything is sent. `Row` is only `Decode`, because a struct that holds a `mem.Secret` cannot be `Encode`.

The name of a secret column cannot be compared with the struct, as it is not there. A wrong name is an error of the database. Values are always sent as parameters, and no error or `Meter` report of this package contains one. The debug text of a `Change`, a `Filter` or a query shows `[REDACTED]`.

Nothing stops a model from having `let passwordHash: String`. Then it is an ordinary column, and is sent with the rest.

### Relations

All `load` functions for many children take `atMost`, for all the children together. `BelongsTo.load` needs none, since it finds at most one for each record it is given.

`HasMany.count`:

```sql
SELECT "bird_id", COUNT(*) FROM "nests" WHERE "nests"."bird_id" IN (?, ?, ?) GROUP BY "bird_id"
```

`ManyToMany.set` compares through a dictionary, and attaches only what is new.

### Indexes

- `NewColumn.references(...)` in a migration makes an index on that column, unless a key or an index of the table begins with it. MySQL, Rails and Django do this already. `.references(..., indexed: false)` turns it off. The index has a name of its own, so a later step can still add one on the same column. SQLite refuses to drop a column that has an index, and MySQL one with a foreign key. So `dropColumn` first asks the catalog for them and drops them, as PostgreSQL does by itself.
- `nests.check(db)` asks the catalog whether some index begins with the foreign key, and is an error if not. Call it in a test after the migrations have run. It is one statement, and sees indexes made by hand.

### What each operation costs

This table is the contract. A test with `Meter` holds each line. `n` is the number of records given, `m` the number of related keys, and a batch is 500 rows, or fewer when a row has more than 60 columns.

| Operation | Statements | Rows held |
| --- | --- | --- |
| `find`, `first`, `exists`, `count`, `sum` | 1 | 1 |
| `limit(k).fetch` | 1 | k |
| `atMost(k).fetch`, also of `Sql` | 1 | k + 1 |
| `page` | 2 | size |
| `part` | 1 | size + 1 |
| `each`, for N rows found | N / size, rounded down, + 1 | size |
| `insert`, `delete`, `update` | 1 | 1 or 0 |
| `save` | 1, or 2 when the database reports no change | 0 |
| `upsert` | 1 | 0 |
| `insertAll` | n / 500, rounded up. One more at most if some have keys and some do not | 0 |
| `upsertAll` | n / 500, rounded up. More if some have the same key: the second of each makes another round | 0 |
| `HasMany.load`, `HasMany.count`, `BelongsTo.load` | n / 500, rounded up | `atMost` + 1, or one for each key |
| `ManyToMany.load` | 2n / 500, rounded up to whole batches | `atMost` + 1 pairs |
| `attach`, `detach` | m / 500, rounded up | 0 |
| `set` | 1 + removed / 500 + added / 500, each rounded up | the old pairs |

**Promised as well**

- No property or method of a record sends anything. Only functions that take a database do.
- No statement of the package joins two to-many relations, so results never multiply.
- Work in memory is linear in the rows held plus the records given. A dictionary, never a search, matches children to parents.
- Every function that answers with a list of rows was given a number by the caller, except `fetchAll`.

**Not promised**

- How long a statement takes. `count` and `page` read every matching row. A filter without an index reads the table, and so does `contains` even with one. `OFFSET` reads what it skips.
- What happens inside `Sql`, `Filter.raw` and `sql` of a column.

**What can still be done wrong**

- Calling `find`, `save` or `insert` in a loop. The compiler cannot see this. `Meter` can, and the batch forms are the answer.
- `atMost(100_000_000)`. The number is there to be read in review.
- `json.decode` of a body straight into a model, which lets a client set every field.
- `save` writes all columns, so it can undo a change that someone made since the record was read. Use `update` with a filter on what you read, as `wisp_queue` does.
- A query in a loop whose text differs each time, such as an `IN` list that grows. `Meter` counts it, but does not stop it.

### Compatibility

The version becomes 0.2.0. Most changes are compile errors, which is the intent. The rest need care.

| Change | Who notices |
| --- | --- |
| `key()` is required | Every model: `Entry` and `Beat` in `wisp_queue`, `Sighting` in the starter |
| `Column` in migrations becomes `NewColumn` | Every migration that uses it |
| `after` is gone | Only tests |
| `sum`, `least` and `most` answer with the type of the column instead of a `SqlValue` | Only tests |
| Strings become columns | Every filter, order and change. In `wisp_queue` that is `queue.finch` and `timetable.finch` |
| `fetch` without a bound becomes `fetchAll`, and `limit` comes after filters and orders | `wisp_queue` and the starter already call `limit` last before every `fetch`, so nothing |
| `conflict: ["name"]` becomes a `Key` with its type written out | `queue.finch:66`, `timetable.finch:69` |
| `load` needs `atMost` | Only tests |
| **Silent:** `neither` and `differs` now find rows with null | Only tests use them |
| **At run time:** no `delete` without a filter, no order with `each` | Nobody in this workspace |
| **Schema:** `references` makes an index | Databases that ran the migration keep what they have. New ones get the index. Say so in the release notes, and add an index by migration where it is missing |

`folio` uses only `wisp_queue`, and needs no change. The tables of `wisp_queue` do not change.

### What was checked

- **Compiled and run** (Finch 0.1.0, SQLite): a prototype of about 300 lines with `Column`, `OptionalColumn`, `Named`, `Key`, `Bounded`, `only`, `Sql`, `Input`, `Meter`, `raised` and the refusal to update without a filter. The endpoints in the guide compiled against that prototype and the real `wisp`, except for `.insert(db)` in `create`, which the prototype lacks. The code under "Today" compiled against the current package.
- **Compiled in small separate programs**: tuple keys with `find`, `Key.of` by number of columns, `HasMany.by` with its `where` clause, `Winner`, and the comparison of kinds. Also `SecretColumn.to`, and reading a struct with a `mem.Secret`, using a copy of a draft of that type. It has been added to Finch since.
- **Built since**: all steps of the plan. Where it came out otherwise than proposed, the text above says so.
- **Compiled and run** (SQLite): `Cursor` and `part`, for four orders and four sizes over 1,003 rows with many ties, each giving exactly the rows of one full read. That test used the usual condition. The branches gave the same rows in a separate test of 40,000 on SQLite, and for one part on the two servers.
- **SQL run** on SQLite 3.54, PostgreSQL 17 and MySQL 8.4, with values written into the text: both forms of upsert with older, equal, tied and newer rows, the clash on another index, `IS NOT TRUE`, the grouped count, `raised`, and the catalog queries for indexes. Plans were read for the paging conditions.

## Drawbacks

- **Columns are declared by hand**, one line each. Without macros or key paths there is no way around it. A model with 20 columns that are all filtered has 20 more lines.
- **`Bird.weight()` has parentheses**, because Finch has no static constants.
- **Two column types** have to be learned. Nothing says which one is needed. A `Column` on a field that may be null finds the same rows, but cannot be set to nil.
- **Some statements take a few microseconds longer to prepare.** The fields of the struct are listed once more, for the kinds. A `SELECT` with three filters takes 22 microseconds as before, a `find` 31 instead of 29, and a `count` 15 instead of 9, on SQLite in memory. Until each statement made only one `Shape`, a `SELECT` took 11 more.
- **Every program that uses the package has to be changed.** There are few now, so the time is right.
- **Numbers invite guessing.** Some people will write `atMost(1_000_000)` everywhere. That is still better than no number, since it stops a program before its memory runs out.
- **Joins stay strings.** A renamed column breaks `Sql<Row>` at run time. A test that runs each such query once, on an empty table, finds it.

## Rationale and alternatives

**Do nothing, and fix the bugs.** The list of bugs should be fixed in any case, and the plan begins with it. But four of them have one cause: `Query` offers methods that make no sense with a limit. Two types end that class of mistake.

**Columns as constants.** Finch refuses all three ways to write them:

```text
static let name = ...              error[E0100]: expected `init` or `func` inside `impl`, found let
let birdName = Column<...>(...)    error[E0405]: module-level `let birdName` must be a compile-time constant
struct BirdColumns { let name: Column<...> = Column(...) }
                                   error[E0301]: default value for field `name` must be a compile-time constant
```

**One column type with `V?` for nullable columns.** Comparing should then take a `V`, but two methods with the same name for `V` and `V?` are refused: `error[E0230]: duplicate declaration of below(_:) (overloading by type or where clause is not allowed)`.

**`{ bird in bird.weight }` as a column**, found by running it on a record of marker values. It fails for Booleans, which have only two values, and a closure would make a query neither comparable nor sendable.

**Generating the columns with a tool.** It would save the lines, and costs a build step and files nobody reads. It can be added later without a change to the library.

**A default for `key()`.** `associatedtype Id = Int` is refused: `error[E0100]: expected associatedtype or func inside trait, found =`.

**`fetchAs(db)` instead of `only<T>()`.** I built it first. All type arguments must be given or none (`error[E0367]: wrong number of generic arguments for fetchAs: expected 2, found 1`), and the type cannot be inferred through `.orAbort()?`. So each call needed an extra line. A metatype argument, `as: BirdLine.self`, does not exist in Finch.

**`fetch` with a silent default limit.** A list that is quietly cut at 1,000 is a bug that is found months later.

**A cursor of the database**, as `DECLARE CURSOR` makes. It gives one unchanging view, but holds a connection and a transaction until the client comes back, which may be never. It cannot survive a restart or reach another server. For a long read inside the program, `each` needs no such thing.

**A cursor that is only a key**, `after(id)`. The first draft had it. It works for one order, and every other list would have fallen back to `OFFSET`.

**Joins in the builder.** They need table aliases, nullable sides, and row types made of several models. `folio`'s two examples would also need `UNION ALL` and `CASE`. SQL says all that already. What was missing was reading the rows without a mapping, and `Sql<Row>` does that.

**Checking SQL when compiling**, as `sqlx` and `sqlc` do. It is the best answer to strings, but needs macros or a generator, and a database while building.

**A `mem.Secret` as a field of the model.** It is refused: ``error[E0255]: cannot synthesize `Encode` for `Account`: stored field `passwordHash` of type `Secret<String>` does not conform to `Encode` ``. A model is written through `Encode`, and `mem.Secret` must never have it.

**A second `Secret` type in this package**, that only the writer of rows can encode. The first draft had it, and it worked. But `json.encode(account)` then failed only when it ran, and there would be two types with one name and different rules.

**A secret that is written as null, or left out.** Then one struct could be the reply. But a job or a backup written as JSON would lose the value silently. A reply without the hash should not have read it either.

**Refusing conditional upserts on MySQL.** That was my first plan. The guarded form turned out to be atomic, and safer than what is there now.

**Finding N+1 by watching which records came from which query**, as Bullet does. It needs records that know where they came from. Counting texts needs nothing from the model, and sees hand-written SQL as well.

### Left out on purpose

| Not here | Instead |
| --- | --- |
| Joins, `UNION`, `GROUP BY`, window functions, `WITH` | `Sql<Row>` |
| The newest three children for each parent | `Sql<Row>` with `ROW_NUMBER() OVER (PARTITION BY bird_id ORDER BY id DESC)`, which ran on all three databases |
| Lazy loading, sessions, identity maps, change tracking | Nothing. They are what makes DTOs necessary |
| Callbacks, validation, soft deletion, timestamps | Ordinary functions around `insert` and `update` |
| Different values for many rows in one `UPDATE` | `upsertAll`, or a loop inside a transaction |
| Relations over several key columns | `Sql<Row>` |

## Prior art

Where a claim comes from a page I read, it is linked. The last paragraph lists what I could not confirm.

### Why JPA and the Kotlin libraries lead to DTOs

**Hibernate.** An entity belongs to a session. Once it ends, "the proxy is no longer fetchable, and instead its methods throw the hated `LazyInitializationException`" ([introduction, 5.6](https://docs.hibernate.org/orm/6.6/introduction/html_single/Hibernate_Introduction.html)). The same text calls N+1 "the most common cause of poorly-performing data access code in Java programs", and warns that joining two collections gives a cartesian product. An object that may throw when a serializer reads it cannot be a reply, so people copy it. Well-known guides recommend DTO projections for all reading ([Janssen](https://thorben-janssen.com/dto-projections/)).

**Exposed.** "Entities stick to a transaction that was used to load that entity", and all access has to be inside one ([transactions](https://www.jetbrains.com/help/exposed/transactions.html)). Setting a property is written later, at the end of the transaction or before the next select ([DAO](https://www.jetbrains.com/help/exposed/dao-crud-operations.html)). Its SQL side gives rows whose cells are read one by one, which is again a mapping (this last from memory).

**Ktorm.** Entities are interfaces, made by a JDK proxy ([entities](https://www.ktorm.org/en/entities-and-column-binding.html)). Data classes are allowed, but then each table needs a hand-written `doCreateEntity`, and `flushChanges` does not work ([any class](https://www.ktorm.org/en/define-entities-as-any-kind-of-classes.html)).

*The common cause is that the object is alive.* It has a session, a proxy or a list of changes. **We take** the lesson that a model must be dead data.

### How others avoid the second struct

- **Ecto** has one schema and `cast(params, permitted)`. "All parameters that are not explicitly permitted are ignored" ([Changeset](https://ecto.hexdocs.pm/Ecto.Changeset.html)). `Input` is this idea with typed columns, and refuses where Ecto ignores. A changeset as a value that also carries validation is more than we need.
- **Diesel** has separate traits for reading, inserting and changing, and says that you will typically not use `Queryable` and `Insertable` together ([derives](https://github.com/diesel-rs/diesel/blob/master/guide_drafts/trait_derives.md)). In `AsChangeset`, `None` means "leave it", and `Option<Option<T>>` is needed to write null. We refuse this: it is safe, but it is three structs.
- **sqlx** "is not an ORM". `query_as!` reads SQL into a struct you name, checked against a database while building ([README](https://github.com/launchbadge/sqlx)). `Sql<Row>` is the same without the check.
- **sqlc** makes the structs from the SQL ([select](https://docs.sqlc.dev/en/latest/howto/select.html)). No mapping by hand, but a build step.
- **GRDB** is the closest relative. Records are plain structs that "are not uniqued, do not auto-update, and do not lazy-load" ([README](https://github.com/groue/GRDB.swift)). We keep its model of records.
- **Prisma** gives every `select` its own result type, and `omit` hides a password in one query or everywhere ([select](https://www.prisma.io/docs/orm/prisma-client/queries/select-fields), [omit](https://www.prisma.io/docs/orm/prisma-client/queries/excluding-fields)). It needs types made up on the spot, which Finch lacks. A declared projection comes near. A secret column is a stronger `omit`, since it has to be asked for.

### N+1, fan-out and loading

- **Active Record** loads lazily and adds `strict_loading`, which raises instead, also in a mode for N+1 only ([Core](https://api.rubyonrails.org/classes/ActiveRecord/Core.html)). **Bullet** finds N+1, unused loading and missing counter caches, and can make a test fail ([README](https://github.com/flyerhzm/bullet)). **Laravel** has `preventLazyLoading`, and now a beta that loads automatically ([relationships](https://laravel.com/docs/12.x/eloquent-relationships)). **SQLAlchemy** has `raiseload` ([loading](https://docs.sqlalchemy.org/en/20/orm/queryguide/relationships.html)). All four repair a default we do not have. From Bullet we take failing a test, and counting children as a separate need.
- **SQLAlchemy** `selectinload` sends one statement for each 500 keys, as we do. `joinedload` of a collection makes you call `unique()`, a reminder that the join multiplied the rows.
- **Django** limits `select_related` to single-valued relations "to avoid the much larger result set" ([QuerySet](https://docs.djangoproject.com/en/5.2/ref/models/querysets/)). We go one step further and never join.
- **Ecto** says a limit in a preload applies to the whole result and not to each parent, and shows a window function ([Query](https://ecto.hexdocs.pm/Ecto.Query.html)). For the same reason we have `atMost` for all children together, and no limit for each parent.
- **SeaORM** added a loader with two queries because a join sends the one side again for each of the many ([loader](https://www.sea-ql.org/SeaORM/docs/1.1.x/relation/data-loader/)). **Diesel** says the same of joins over three or more tables ([associations](https://docs.diesel.rs/2.2.x/diesel/associations/index.html)).
- **Drizzle** sends exactly one statement, with lateral joins and JSON, and allows a limit for each parent ([queries](https://orm.drizzle.team/docs/rqb)). It is elegant, but the SQL is far from what was written. **Prisma** batches `findUnique` calls of the same tick ([performance](https://www.prisma.io/docs/orm/prisma-client/queries/query-optimization-performance)). That hides the loop, and works for that one call only.
- **Fluent** fails when you read a relation that was not loaded, and loads each with one more query ([relations](https://docs.vapor.codes/fluent/relations/)). We avoid the failure by not having the property.

### Paging, bounds, writes and indexes

- **jOOQ** has a `SEEK` clause because `OFFSET` gets slow at high page numbers ([seek](https://www.jooq.org/doc/latest/manual/sql-building/sql-statements/select-statement/seek-clause/)). It warns of null in `NOT IN` ([IN](https://www.jooq.org/doc/latest/manual/sql-building/conditional-expressions/in-predicate/)), and can log or refuse an update without a condition ([Settings](https://www.jooq.org/javadoc/latest/org.jooq/org/jooq/conf/Settings.html)). We take all three, always on.
- **GitLab** met the trap described under Cursors. Its [guide](https://docs.gitlab.com/development/database/keyset_pagination/) says that `OR` is hard for PostgreSQL to use an index with, and its own library writes a `UNION` when several columns are sorted. We do the same, for all orders.
- **Laravel**'s [`cursorPaginate`](https://laravel.com/docs/12.x/pagination) needs an order that is unique and has no nulls, and leaves that to the caller. We add the key and allow null. **Rails** 8 lets [`in_batches`](https://rubydoc.info/docs/rails/8.0.0/ActiveRecord/Batches) go by other columns, but still ignores an order set on the query. A [report](https://github.com/prisma/prisma/issues/11138) says that **Prisma**'s cursors were no faster than an offset. I did not check whether that has changed.
- **Elasticsearch** refuses to page past 10,000 hits and points to `search_after` ([paging](https://www.elastic.co/docs/reference/elasticsearch/rest-apis/paginate-search-results)).
- **Active Record** has `find_each`, because loading a whole table may not fit in memory ([querying](https://guides.rubyonrails.org/active_record_querying.html)). None of the pages I read showed a library that *requires* a bound. This is the least proven part of the design.
- **Ecto** refuses to compare with nil. So do we, in the compiler. It allows an upsert with a condition on PostgreSQL, and notes that MySQL has no conflict target ([Repo](https://ecto.hexdocs.pm/Ecto.Repo.html)). **Django** requires the conflict columns only on PostgreSQL and SQLite.
- **MySQL** itself advises against `ON DUPLICATE KEY UPDATE` on tables with several unique indexes ([manual](https://dev.mysql.com/doc/refman/8.4/en/insert-on-duplicate.html)), and against comparing rows as tuples when an index should be used ([manual](https://dev.mysql.com/doc/refman/8.4/en/row-constructor-optimization.html)).
- **Rails** and **Django** make an index for each reference unless told not to ([Rails](https://guides.rubyonrails.org/active_record_migrations.html), [Django](https://docs.djangoproject.com/en/5.2/ref/models/fields/)).

**Not confirmed.** I found no official Hibernate text that says "use DTOs", only third parties. I could not find the default of jOOQ's settings. The MySQL page does not say in which order the assignments of an upsert are made. The order above rests on my tests on 8.4. That MySQL makes an index for a foreign key by itself is from memory.

## Unresolved questions

1. **Is a required bound right?** Settled: no. There is `fetchAll`.
2. **Should strings stay beside typed columns?** Settled: no, they are removed. Two ways to write a filter are not thin. Names stay strings where there is no model: in migrations, in the table of a `ManyToMany`, in `raw` and in `Sql`.
3. **Should `page` have an end?** Settled: no. See "Going through many rows".
4. **Should `Input` be here or in a package of its own?** It is the only part about clients rather than databases. It needs `Column` and the reader of rows, so I put it here.
5. **Does `Meter` belong here or in `sql`?** It works with any SQL.
6. **Can `save` do without its second look?** Finch's MySQL driver sets `CLIENT_FOUND_ROWS`, so `update` counts matching rows on all three databases. The look is only needed for a model that has nothing but a key.

## Future possibilities

- Streaming, for exports and reports. Its form is open until Finch's own RFC on streaming queries is settled: any order, one consistent view and no limit, since a limit is only there for what returns an array. It holds a connection until it ends, so it does not replace `part`. Finch's drivers must first hand over rows one by one, see `finch-issues/streaming-queries.md`.
- Going backwards from a cursor, for a "previous" button.
- `load(db, for: birds, first: 3)` for each parent, by a window function.
- A tool that writes the column functions from the struct.
- A test helper that runs `EXPLAIN` for each statement a `Meter` saw, and points out scans.

## Implementation plan

Each step can be merged alone, with everything passing. The first two are worth doing even if the rest is refused.

| # | Step | Tested by |
| --- | --- | --- |
| 1 (done) | **Fix what is wrong today**, without new API: `set` through a dictionary and only new pairs, `insertAll` in two groups, nulls in `having` and `neither`, errors for a limit or order that `each`, `after`, `exists` and `sum` would ignore | A test for each row of the table above. `set` with 20,000 pairs, counted with `MockSqlDb` |
| 2 (done) | **Guard `upsert` on MySQL** against other unique indexes | `tests/databases.finch`: a table with two unique indexes. It failed before |
| 3 (done) | **`Meter`**, and the table of costs as tests | Each line of the table that exists already, for 0, 1, 500 and 501 records. The others come with their steps |
| 4 (done) | **`Bounded`**: `limit`, `atMost`, `only`. `Cursor` and `part`. `Query.fetch` becomes `fetchAll`. `everyRow` | Existing tests, changed. A `compile_fail` example in the README for `fetch` without a bound. `only` with a wrong name sends nothing |
| 5 (done) | **`Sql<Row>`** | A join and a `UNION ALL` on all three databases, its own `LIMIT`, no rows with a wrong column |
| 6 (done) | **`Key`, `Id` and typed columns**, instead of the strings and not beside them. `wisp_queue` and the starter moved in the same step. `NewColumn` in migrations. `after` removed | Every existing test in its new form. A wrong name and a wrong kind send nothing. Tests of `wisp_queue` on all three databases |
| 7 (done) | **`keep`, `upsertAll`, `raised`, `lowered`, and `sql` of a column** | Older, tied, equal and newer rows in both directions. Four tasks that write one row at once, 1,000 times. Two equal keys in one list. `tests/saving.finch`, on all three databases |
| 8 (done) | **`Input` and secret columns**, with the endpoints of the guide in the README | A field that may not be set, null, a wrong type, nothing sent. A secret column is in no reply, and `save` keeps it. `only` without `revealing` sends nothing. A `compile_fail` example of a model with a `mem.Secret` |
| 9 (done) | **`count` and `atMost` on relations**, index with `references`, `check` | 1,200 parents. A table without an index fails `check` on all three databases |

Step 6 is the largest, and touches every caller. Everything before it stands without it. `README.md` changes with each step, and its list of limits gets shorter with steps 5 and 6.

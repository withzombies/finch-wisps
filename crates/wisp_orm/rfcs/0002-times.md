# RFC 0002: Times in a database

**Status:** Accepted as a whole on 24 December 2026, with the recommended answers. Not implemented yet, except for the repair below. *Today* means Wisps `90d5b11` with the Finch installed on 24 December 2026. Code marked `ignore` shows the proposal, or is part of a longer program.

**Repaired already, on 24 December 2026:** the nine digits, and a forgotten column is an error. The new kinds, models without `columns()` and an error for years before 0 are still only proposed.

## Summary

A field of the type `datetime.Instant` is accepted today, and then sorted and compared wrongly. This proposes:

1. **An `Instant` is saved as text in UTC with always nine digits**, `2026-12-24T10:00:00.500000000Z`, on all three databases. That sorts correctly, and what is read equals what was saved. **This alone repairs the bug.** It is one function in `wisp_orm` and needs no new API.
2. **Four kinds for migrations**, named after the types: `.instant`, `.civilDate`, `.civilTime` and `.civilDateTime`.
3. **No list of columns by hand.** For times, a small change in `wisp_orm`. For enums, Finch has to say which fields a struct has.
4. **Nothing sets a time by itself.** The program passes the time, as it passes every other value.

```finch,ignore
struct Bird: Encode, Decode { let id: Uuid = .unset; let name: String; let seen: datetime.Instant }

Table.new("birds").id(.uuid).column("name", .string(100)).column("seen", .instant).index(["seen", "id"])
Bird.query().filter(Bird.seen.below(noon)).sorted(by: Bird.seen.ascending())
```

## Motivation

**The order is wrong.** `Instant` leaves out zeros at the end of a second ([datetime.finch:378](../../../../finch-lang/stdlib/datetime/datetime.finch)). A whole second has no point at all, and `.` comes before `Z`. So `10:00:00.5Z` sorts before `10:00:00Z`. Five birds were seen at 0, 200, 250, 500 and 1000 ms. This is the same on SQLite, PostgreSQL and MySQL:

| Asked | Answer today | Right |
| --- | --- | --- |
| `sorted(by: seen.ascending())` | 250, 200, 500, 0, 1000 | 0, 200, 250, 500, 1000 |
| `below` 225 ms | nothing | 0, 200 |
| `least` and `most` of 0 and 500 | 500 and 0 | 0 and 500 |
| `raised(to: 500)` on the row with 0 | **stays 0** | 500 |
| `part`, two at a time | 250, 200, then 500 … | 0, 200, then 250 … |
| `equals` 500 ms | right | |

`raised` is the worst, because it loses a change and says nothing. `Winner` fails in the same way: an upsert with a newer time was refused as older. `part` finds every row, but in the wrong order. `equals` is right because the same time always gives the same text.

**`CivilDate`, `CivilTime` and `CivilDateTime` are right already.** They have no letter at the end, and a shorter text comes first. This was tried too.

**A model with a required `Instant` refuses every query.** The library learns the columns by letting the struct read made-up values, and nothing it makes up is a time ([cells.finch:345](../src/cells.finch#L345)):

```text
write columns() by hand for this model, because nothing can stand in for its field seen
```

**The list by hand is a trap of its own.** Below, `columns()` forgets `eggs`, a field with a default. The bird is saved with 4 eggs and read with 0. A `save` after that would write the 0.

```text
Bird(id: 1, size: Size.large, eggs: 4)            what insert answered
ok(some(Bird(id: 1, size: Size.large, eggs: 0)))  what find answered
```

**So everybody uses numbers.** [`wisp_queue`](../../wisp_queue/src/entry.finch#L5) counts milliseconds and [`wisp_sessions`](../../wisp_sessions/src/row.finch#L6) counts seconds. Only a comment says which. The compiler accepts one for the other.

## Guide-level explanation

### Which type

| You mean | Field | Kind | Saved as |
| --- | --- | --- | --- |
| When something happened, or will expire | `Instant` | `.instant` | `2026-12-24T10:00:00.500000000Z` |
| A day, such as a birthday | `CivilDate` | `.civilDate` | `2026-12-24` |
| A time of day, such as an opening hour | `CivilTime` | `.civilTime` | `10:00:00`, or `10:00:00.5` |
| What a clock on the wall shows | `CivilDateTime` | `.civilDateTime` | `2026-12-24T10:00:00` |

An `Instant` has no time zone. Convert it when you show it: `bird.seen.inZone(zone)`. For a meeting that stays at nine o'clock when the clocks change, save a `CivilDateTime` and the name of the zone in two columns. Do not save a `Zoned` if you want to sort by it. Its text begins with the local time.

### In SQL of your own

Send a time as the library saves it:

```finch,ignore
Bird.query().filter(.raw("seen > ?", wisp_orm.saved(noon)?))
```

SQLite's `unixepoch(seen)` reads the text as it is, and so does `seen::timestamptz` in PostgreSQL.

### Created and changed

```finch,ignore
func rename<DB: sql.SqlExecutor>(_ db: DB, _ id: Uuid, _ name: String, at now: datetime.Instant) -> Result<Int, sql.SqlError> {
    Bird.query().keyed(id).update(db, [Bird.name.to(name), Bird.changedAt().raised(to: now)])
}
```

The handler asks its `datetime.Clock` once and passes the answer on. All rows of one request then have the same time, and a test passes a fixed one. `raised` keeps the later time if a server's clock is behind.

To avoid forgetting it, put `changedAt` into the one function that makes the changes. A UUID of version 7 already tells roughly when a row was made.

## Reference-level explanation

### The repair

A record is written through `Encoder`, and there an `Instant` is a text like any other ([cells.finch:140](../src/cells.finch#L140)). The library must not guess, since a `String` may hold the same letters. So it asks the type:

1. If a cell is text in the form that `Instant` writes, fill it up to nine digits.
2. Let the type read the longer text and write it again.
3. If that gives the first text, the zeros mean nothing to this type, and the longer one is saved. Otherwise the cell stays as it was.

A `String` writes the longer text back, so it is never touched. A type of your own that holds an `Instant` and writes it as text works too. For a record the answer is kept for each column during one statement.

The same function is used for values in filters, changes, keys and secret columns, so both sides of a comparison always have the same form. `cellOf`, `saved` and a few private functions then need `Encode & Decode` instead of `Encode`. Models and columns have both already.

Reading does not change. `Instant` reads any number of digits. Inside a list or a struct that is saved as JSON, times stay as they are, since nothing sorts by them.

### Precision

`Instant` has nine digits, so nine are saved. **There is no rounding, and so no rule about it.** The record that `insert` answers with equals the one that `find` reads. Native types keep six digits in PostgreSQL and MySQL. PostgreSQL made `.123456789` into `.123457`.

Years before 0 have a minus sign, and text then sorts them the wrong way round. An `Instant` in such a year is an error when it is saved or compared. Years after 9999 are refused by `Instant` itself. A `CivilDate` before year 0 can be saved, but does not sort. The README says so.

### Kinds

| Kind | SQLite | PostgreSQL | MySQL |
| --- | --- | --- | --- |
| `.instant`, `.civilDateTime` | `TEXT` | `VARCHAR(30) COLLATE "C"` | `VARCHAR(30) CHARACTER SET ascii COLLATE ascii_bin` |
| `.civilDate` | `TEXT` | the same with 11 | the same with 11 |
| `.civilTime` | `TEXT` | the same with 18 | the same with 18 |

This is what `.uuid` does already. Comparing by byte is exact, and an index works: MySQL reads a range of it for `seen > …`.

### Columns without a list

**Times, in `wisp_orm`:** the four forms join the made-up values in `FieldNames`. That is one line.

**Enums, in Finch:** no made-up text is the name of a case, and the library cannot find out the names. The compiler knows the fields. It should write one more function wherever it writes `decode`:

```finch,ignore
pub trait FieldVisitor {
    func field<T: Decode>(_ name: String, hasDefault: Bool)
}

pub trait Decode {
    static func decode<D: Decoder>(from decoder: D) -> Result<Self, DecodeError>
    /// Every field, in order. A `decode` written by hand names none unless it says so.
    static func visitFields<V: FieldVisitor>(_ visitor: V) {}
}
```

Then nothing has to be made up, and types that check what they read, such as an `Email`, work as well. `columns()` stays only for a `decode` written by hand.

**Until then**, a list that forgets a field must be an error. When a whole model is read, a field that the row does not have is `.columnNotFound`, also if it has a default.

### Rows that exist

Old text can be read, but it does not equal the new text in a comparison. So it has to be rewritten once. This statement works on all three databases:

```sql
UPDATE birds SET seen = CONCAT(SUBSTR(seen, 1, 19), '.',
    SUBSTR(CONCAT(REPLACE(SUBSTR(seen, 21), 'Z', ''), '000000000'), 1, 9), 'Z') WHERE LENGTH(seen) < 30
```

It goes into the README and not into the library, since nobody is known to have such rows. The two crates that save numbers may keep them. They are right, and smaller.

### What belongs where

| | Wanted elsewhere | One right behaviour | Only possible there | So |
| --- | --- | --- | --- | --- |
| Nine digits in a database | Only where text is sorted | For databases | No | `wisp_orm` |
| Kinds, and stand-ins for times | No | No | No | `wisp_orm` |
| The fields of a struct | Yes: descriptions of an API, options of a program | Yes | **Yes** | Finch, `Decode` |
| Sending a time as a time | Yes, all who use `sql` | Yes | **Yes** | Finch, later. See below |
| Who sets `changedAt` | | No | | The application |

Nothing changes in `datetime`.

## Drawbacks

- **Text is larger.** With a million rows in PostgreSQL, the index takes 47 MB instead of 21, and the table 65 instead of 42. Counting 586,650 rows through a filter took 17 to 20 ms, against 15 to 16 for the native type.
- **Other programs see text.** `seen > now()` needs a cast in PostgreSQL, and a tool for charts has to be told.
- **Saving costs more.** In the prototype, 50,000 rows with two times each took 590 to 950 ms, against 430 to 490 today. That was SQLite in memory, five runs, on a busy machine.
- The kinds have long names. They are the names of the types.

## Rationale and alternatives

- **Do nothing**, and tell people to use numbers. The type is accepted, so the mistake would go on, and `raised` loses changes.
- **Refuse `Instant`.** Honest, but as much work as the repair.
- **Native types now.** This is what the others do, and today's drivers are not ready for it:
  - Finch's PostgreSQL driver sends each text as `text` ([messages.finch:313](../../../../finch-lang/stdlib/postgres/messages.finch)). An insert fails with `column "t" is of type timestamp with time zone but expression is of type text`. A cast helps, but would be needed at each place that writes a value.
  - It answers `2026-12-24 10:00:00.5+00`, and `Instant` cannot read `+00`. After `SET DateStyle = 'German'` it answered `24.12.2026 15:30:00.123457 IST`.
  - MySQL refuses the text `2026-12-24T10:00:00.123456789Z`. Its `DATETIME` without a number rounds to whole seconds. `TIMESTAMP` changes with the zone of the session and ends in 2038.
  - SQLite has no such type, so there would be three forms, and tests on SQLite would not see the mistakes of the others.
- **Whole numbers**, as microseconds since 1970. Small and fast. But nobody can read them in a table, they cannot hold nine digits for all years, and `Instant` reads only text, so each reader outside the library would have to convert.
- **Nine digits in `Instant` itself.** One line in Finch, but then every JSON answer has `.000000000Z` for the sake of databases.
- **A method `instant` in `Encoder`**, so that a format sees a time as a time. Cleaner than asking the type, and TOML could use it. It needs a change in the core of Finch, and the bug should not wait for that.
- **A type of our own**, like `wisp_orm.Uuid`. That one exists because the standard type cannot be encoded. `Instant` can, so people would go on using it, wrongly.
- **`timestamps()` on a table and automatic values.** RFC 0001 refused callbacks and automatic times, and the evidence below supports it.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Go** | [`RFC3339Nano`](https://pkg.go.dev/time) "removes trailing zeros from the seconds field and thus may not sort correctly once formatted" | The same trap, in the documentation. We can remove it |
| **Django** | `auto_now` [is not updated by `QuerySet.update()`](https://docs.djangoproject.com/en/6.0/ref/models/fields/), and a value that you give to `auto_now_add` is ignored | A time that sets itself is missing where it matters, and hard to test |
| **Laravel** | [Sets `created_at` and `updated_at`](https://laravel.com/docs/12.x/eloquent), in the model's `$dateFormat`. Fractions are cut off, and [a change to keep them](https://github.com/laravel/framework/pull/51363) was closed, partly for compatibility | Choose the precision before anybody has data |
| **Rails** | [Sets both, in UTC](https://api.rubyonrails.org/classes/ActiveRecord/Timestamp.html). [Version 7.0 changed the default precision to 6](https://github.com/rails/rails/blob/v7.0.4/activerecord/CHANGELOG.md), and old migrations needed special care | The same. UTC is the right default |
| **Ecto** | [`utc_datetime` has seconds and `utc_datetime_usec` microseconds](https://ecto.hexdocs.pm/Ecto.Schema.html). Saving the wrong precision fails. [`update_all` does not set `updated_at`](https://ecto.hexdocs.pm/Ecto.Repo.html) | Strict is good, but two types for one thing exist only because of precision. With nine digits, one is enough |
| **Exposed** | [`timestamp`, `datetime`, `date` and `time`](https://www.jetbrains.com/help/exposed/date-and-time-types.html), each a typed column. "Some types may differ for specific database dialects" | One kind for each type, as here |
| **Hibernate** | `Instant` as a native type. Java's clock gives nine digits and the column fewer, so [a version column did not equal itself on H2](https://discourse.hibernate.org/t/explain-why-datetime-types-for-version-get-ole-using-java-15/7085/10), and the update failed | What is read must equal what was saved |
| **PostgreSQL**, **MySQL** | [Microseconds, shown in the zone of the session](https://www.postgresql.org/docs/17/datatype-datetime.html). [`TIMESTAMP` ends in 2038](https://dev.mysql.com/doc/refman/8.4/en/datetime.html) | Native types bring settings of the session with them |

## Verification

- Random times, close together and with one to nine digits, on all three databases. `sorted`, `below`, `atLeast`, `equals`, `least`, `most`, `raised`, `Winner` and `part` must agree with `Comparable` in Finch.
- Each record that is read equals the one that was saved.
- A `String` with `2026-12-24T10:00:00.5Z` in it comes back unchanged. This is the test that would stop the design.
- A model whose `columns()` forgets a field cannot be read.

## Plan

1. **The repair**: nine digits, and an error for years before 0. The tests above, and a line in the README on old rows. About 50 lines, no new API.
2. **Stand-ins for the four types**, and the error for a forgotten column.
3. **The four kinds**, and the table *Which type* in the README.
4. *Finch:* `visitFields`. Then `wisp_orm` stops making up values.

Each can land alone. After step 2, only required enums and types with checks need `columns()`.

## Unresolved questions

1. **The same text on every database, and not PostgreSQL's own type?** Recommended: yes. It works with today's drivers, and a later change is one statement for each column.
2. **Nine digits, and not six?** Recommended: yes. Three more bytes remove every rule about rounding.
3. **Ask Finch for `visitFields`?** Recommended: yes. Only the compiler can list the fields of a struct with a required enum.
4. **No helper for created and changed times?** Recommended: yes, none. Every framework above that has one also has updates that pass it by.

## Future possibilities

- **Native types.** If `sql.SqlValue` had a case for a time, each driver could send and read it properly, in UTC and whatever the session says. `.instant` could then become `TIMESTAMPTZ`. PostgreSQL turned the text into it with `ALTER TABLE … ALTER COLUMN t TYPE timestamptz USING t::timestamptz`. The last three digits would be lost, so it has to be a choice. Leaving the type of every text open is no way out: `SELECT jsonb_build_object('a', $1)` then fails.
- Finch's coming defaults for enums do not help with columns, but a default such as `let size: Size = .small` already makes `columns()` unnecessary.

## What was checked

- **Run, on SQLite 3.54, PostgreSQL 17 and MySQL 8.4:** the table under *Motivation*, before and after. A prototype of steps 1 to 3 in a copy of `wisp_orm`, without the two new errors: its own tests pass. 2,000 random rows came back equal and in order, 200 rounds of `below`, `equals` and `atLeast` had no wrong answer, `part` gave all rows in order, the text that looks like a time stayed, and the statement for old rows worked.
- **Run on one of them:** the forgotten column and `Winner` on SQLite, the latter before and after. What the PostgreSQL and MySQL drivers send, answer and refuse. The sizes and times, once each unless it says otherwise.
- **Compiled with a `visitFields` written by hand**, as a trait of its own. Not in the compiler.
- **Not tried:** the errors for years before 0 and for a forgotten column, sorting by `Zoned`, and PostgreSQL with a collation other than that of the image.
- **From memory:** how Hibernate maps `Instant`. Its guide could not be loaded. That Laravel cuts fractions and why the change was closed is from [the comparison](../../../docs/comparison/orm.md).

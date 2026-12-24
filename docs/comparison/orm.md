# `wisp_orm` compared with seven frameworks

24 December 2026, Wisps commit 90d5b11, Finch 2704fca6. Read: all of `crates/wisp_orm`, its RFC 0001, its users, the SQL of folio, and Finch's `sql` drivers. Nothing in the repository was built or run for this. The bug with times was reproduced through `wisp_orm` by a separate program outside the repository. One query plan and one comparison were run in an empty SQLite in memory.

The seven are Django 6.1, Drupal, Laravel 13, Rails 8.1, Spring Data 4.2, Exposed 1.6 (with Ktor) and Ecto 3.15 (with Phoenix).

Links marked (s) were seen only as a search result. The page itself was not opened.

RFC 0001 already refused joins and `GROUP BY` in the builder, lazy loading, change tracking, callbacks, automatic timestamps and soft deletion. This text looks for evidence for and against that, and does not reopen it without some. Columns as constants (`Bird.weight`) are accepted and coming, so they are not listed as a gap.

**Who uses it.** Seven models: two in `wisp_queue`, one in `wisp_sessions`, three in roost, one in the starter. Folio uses plain SQL and only meets the package through `wisp_queue`.

**What nobody uses yet**, outside tests: `save`, `fetchAll`, `part`, `each`, `sum`, `least`, `most`, `HasMany`, `BelongsTo`, `ManyToMany`, `Sql<Row>` and `Input`. `Meter` is used by one test of `wisp_sessions`. So for half of the package there is no evidence from users, good or bad.

## Models, columns and types

[model.finch](../../crates/wisp_orm/src/model.finch), [columns.finch](../../crates/wisp_orm/src/columns.finch), [cells.finch](../../crates/wisp_orm/src/cells.finch)

**What it does today.** A model is a plain struct with `Encode` and `Decode` from the compiler. Columns that are filtered or changed are declared as typed values. Lists, structs and enum cases with values are saved as JSON text. The library learns the columns by letting the struct decode itself from made-up values.

**How its users use it.**

| User | Models | Declared columns |
| --- | --- | --- |
| `wisp_queue` ([entry.finch:36, 63](../../crates/wisp_queue/src/entry.finch#L36)) | 2 | 11 |
| `wisp_sessions` ([row.finch:23](../../crates/wisp_sessions/src/row.finch#L23)) | 1 | 6 |
| roost ([accounts.finch:18](../../apps/roost/src/storage/accounts.finch#L18), [rooms.finch:17, 36](../../apps/roost/src/storage/rooms.finch#L17)) | 3 | 8 |
| starter ([sighting.finch:13](../../crates/wisp_cli/starter/src/sighting.finch#L13)) | 1 | 3 |

**Their workarounds.**

- **Nobody saves a time as a time.** The queue says "Times are milliseconds since 1970" ([entry.finch:5](../../crates/wisp_queue/src/entry.finch#L5)) and sessions say "Times are seconds since 1970" ([row.finch:6](../../crates/wisp_sessions/src/row.finch#L6)). Two units in two crates of one workspace, and only a comment tells them apart. Five columns are such numbers. Folio does the same with `at`, `changed`, `created` and `expires`.
- **They were right to.** A field of type `Instant` is accepted, and is then wrong without an error. It is saved as text without trailing zeros ([datetime.finch:174, 378](../../../finch-lang/stdlib/datetime/datetime.finch)). `…00.5Z` sorts before `…00Z`, because `.` comes before `Z`. Two times 500 ms apart come out in the wrong order, and `below` misses a row. `sorted`, `raised`, `least`, `most`, `Winner` and `part` compare the same text.
- **A required `Instant` also needs `columns()` by hand.** Neither `""`, a UUID, `[]` nor `{}` can stand in for it ([cells.finch:345](../../crates/wisp_orm/src/cells.finch#L345)), so every query fails with "nothing can stand in for its field". The same holds for a required enum. The list then repeats all fields, and forgetting a new one there is a new mistake.
- **Each field is written up to three times**: in the struct, as a column, and in the migration.
- Folio converts by hand. About 50 calls such as `row.text("owner")?` build its values, for example [sharing.finch:92](../../apps/folio/src/storage/sharing.finch#L92). The ORM already removes this, also for hand-written SQL.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `seen = models.DateTimeField()` | One declaration gives column, type and form. Lookups are strings such as `weight__lt` |
| Drupal | `BaseFieldDefinition::create('created')` (from memory) | Every field is declared in the entity class. Heavy |
| Laravel | `$table->timestamp('added_at', precision: 0)` ([docs](https://laravel.com/docs/migrations)) | Precision is explicit. Model fields are invisible to the compiler |
| Rails | nothing: read from the table | Shortest. The struct cannot be read without the schema |
| Spring | `Instant seen;` in an entity | Typed field, but queries name it in strings or method names |
| Exposed | `val name = varchar("name", 50)` (from memory) | Closest to ours: typed columns, compared without strings |
| Ecto | `field :seen, :utc_datetime_usec` (from memory) | The type says the precision |

**What THEIR users work around.**

- **Precision of times is a trap elsewhere too.** Laravel's default format cuts fractions of a second from values passed to queries. A [change to keep them](https://github.com/laravel/framework/pull/51363) was closed without merging in January 2025, partly for compatibility. The usual advice is to override `getDateFormat` in the model. Deciding this before anyone has data is much cheaper.
- **Magic fields need generators.** [laravel-ide-helper](https://github.com/barryvdh/laravel-ide-helper/blob/master/) (s) writes comments from the tables, so that editors and checkers know the fields. Django has [django-stubs](https://pypi.org/project/django-stubs) (s) with a plugin for mypy. We do not have this problem.
- **Typed JSON columns** are add-ons in Rails: [store_model](https://github.com/DmitryTsepelev/store_model/wiki) (s) and [attr_json](https://github.com/jrochkind/attr_json) (s). We have them without one.
- **`created_at` on every table.** [django-model-utils](https://django-model-utils.readthedocs.io/en/latest/changelog.html) (s) is known for `TimeStampedModel`. Its changelog shows the trap: `modified` was not saved when a caller named the fields to save, and had to be added by force. A UUID of version 7 already gives us the time a row was made.

**Verdict.** Improve in `wisp_orm`. Leave the plain struct as it is.

- *Times*: a bug first, a design second. **S to M.** Proposed RFC **"Times in a database"**. It must solve:
  - one form that sorts correctly on all three databases, either a fixed number of digits or an integer;
  - the unit in the type and not in a comment;
  - a `Kind` for it in migrations, which has none today ([schema.finch:6](../../crates/wisp_orm/src/schema.finch#L6));
  - what happens to rows that were saved in the old form;
  - whether PostgreSQL uses its own type, which today's driver refuses because it sends every text as `text`.
- *Listing the columns of required enums and times*: the same RFC, or language support. A list of field names from the compiler would end the guessing in `cells.finch`.

## Keys and ids

[key.finch](../../crates/wisp_orm/src/key.finch), [uuid_key.finch](../../crates/wisp_orm/src/uuid_key.finch)

**What it does today.** A key has one to three columns, or more with `and`. It is a UUID of version 7 made by the program, a number counted by the database, or a value of your own. The same type `Key` names any unique index for `upsert`.

**How its users use it.** Five generated keys: four UUIDs and one number (jobs). Two keys of their own: `Beat.name` and the pair in [rooms.finch:38](../../apps/roost/src/storage/rooms.finch#L38). Three named unique indexes: `byName`, `byCode`, `byOnlyOne`.

**Their workarounds.**

- Roost's outer layers hold ids as text, so six functions begin with such a line ([rooms.finch:54, 76, 86, 96, 109](../../apps/roost/src/storage/rooms.finch#L54), [accounts.finch:65](../../apps/roost/src/storage/accounts.finch#L65)):

  ```finch
  guard let owner = wisp_orm.Uuid.parse(owner) else { return .ok([]) }
  ```

  This comes from `wisp.Principal`, whose id is text. It is no fault of the key.
- `wisp_orm.Uuid` exists only because Finch's `uuid.Uuid` could be neither encoded nor a default ([uuid_key.finch:12](../../crates/wisp_orm/src/uuid_key.finch#L12)).
- Folio's `facts`, `grants` and `operations` have two or three key columns. All fit `Key` today.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `pk = CompositePrimaryKey("order", "product")` | [Foreign keys cannot point at one](https://docs.djangoproject.com/en/stable/topics/composite-primary-key/), and it cannot be migrated |
| Drupal | `entity_keys` with `id` and `uuid` (from memory) | Two ids for each entity |
| Laravel | `use HasUuids;` | One line. Ordered UUIDs |
| Rails | `primary_key: [:shop, :id]` (from memory) | Relations over several columns work |
| Spring | `@EmbeddedId` with a class (from memory) | A class for each pair |
| Exposed | `CompositeIdTable` (from memory) | Not looked up |
| Ecto | `primary_key: true` on several fields (from memory) | Short |

**What THEIR users work around.** Django took until version 5.2 (from memory) to get keys of several columns, and its page still lists migrations, foreign keys and the admin as limits. Rails' [active_record_doctor](https://raw.githubusercontent.com/gregnavis/active_record_doctor/master/README.md) looks for keys smaller than `bigint` and for foreign keys whose type differs from the key. Ours are always 64 bits, and a wrong type of foreign key does not compile.

**Verdict.** Leave. When Finch's own `Uuid` can be encoded and used as a default, drop ours. **S**, no RFC.

## Filters and queries

[filter.finch](../../crates/wisp_orm/src/filter.finch), [query.finch](../../crates/wisp_orm/src/query.finch)

**What it does today.** A query is a value that every method narrows. Filters are typed and belong to one model. Null is handled explicitly. A named scope is an ordinary function that returns a `Query`.

**How its users use it.** Every user filters by `equals`, and the queue also by `atMost`, `below`, `among`, `isMissing` and `isPresent`. Nobody uses `either`, `neither`, `within`, `contains`, `startsWith` or `raw`.

**Their workarounds.**

- Scopes need no feature. The queue writes three lines ([queue.finch:102](../../crates/wisp_queue/src/queue.finch#L102)):

  ```finch
  func all() -> wisp_orm.Query<Entry> { Entry.query().filter(Entry.queue().equals(self.name)) }
  func waiting() -> wisp_orm.Query<Entry> { self.all().filter(Entry.failedAt().isMissing()) }
  ```

- **Folio does not trust `LIKE` for a prefix**, and is right. It writes a range, "not a comparison of each key, so that the index is used" ([facts.finch:71](../../apps/folio/src/storage/facts.finch#L71)). It appears twice, the second time in [projections.finch:148](../../apps/folio/src/storage/projections.finch#L148). Our `startsWith` sends `LIKE ? ESCAPE '!'` ([filter.finch:109](../../crates/wisp_orm/src/filter.finch#L109)). SQLite scanned the table for that, and searched the index for the range. [SQLite's rules](https://www.sqlite.org/optoverview.html) say why: an ordinary index does not serve its `LIKE`, which ignores capitals. The README warns only about `contains`.
- `among(ids)` puts all values in one statement ([filter.finch:114](../../crates/wisp_orm/src/filter.finch#L114)). Relations batch by 500, but this does not, and the README does not say so. Read, not run.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `Bird.objects.filter(weight__lt=20)` | Short. A misspelt name fails only when run |
| Drupal | `->condition('weight', 20, '<')` | Strings. Every entity query must say `accessCheck` |
| Laravel | `Bird::where('weight', '<', 20)` | Strings |
| Rails | `Bird.where(weight: ...20)` | Ranges are neat. Names unchecked |
| Spring | `findByWeightLessThan(20)` | Checked at start. Names grow |
| Exposed | `Birds.weight less 20.0` | Typed, as ours |
| Ecto | `where: b.weight < 20.0` | Checked by a macro. Reads best |

**What THEIR users work around.**

- **Hidden filters are the most regretted feature here.** Rails' `default_scope` has [articles telling people never to use it](https://piechowski.io/post/why-is-default-scope-bad-rails/) (s), and [GitLab proposed to ban it](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/33847) (s). `unscoped` removes every filter, also the one that keeps customers apart.
- **Soft deletion is built on it and shares its fate.** [paranoia](https://raw.githubusercontent.com/rubysherpas/paranoia/core/README.md) now says that it has "some surprising behaviour" and "is not recommended for new projects". It also needs partial indexes, since a unique index cannot use `deleted_at` that is null. Its successor [discard](https://github.com/jhawthorn/discard) (s) hides nothing by default. Laravel's `SoftDeletes` still [hides rows automatically](https://laravel.com/docs/eloquent).
- **Drupal checked access silently, and gave that up.** Since 9.2 a query without `accessCheck` is deprecated, and [Drupal 10 refuses it](https://www.drupal.org/node/3201242) (s). It now has to be said. That is our rule of `everyRow()`.
- **Spring's method names become too long.** [One issue](https://github.com/spring-projects/spring-data-commons/issues/1652) (s) shows a name of 96 letters.

**Verdict.** Leave the design. Fix `startsWith` in `wisp_orm`: a range where the column compares by byte. **S**, a bug and no RFC. The range respects capitals, so results on SQLite change, and that must be in the README. Say in the README how many values `among` takes. Never add default scopes or automatic soft deletion.

## Reading: fetch, only, pages, cursors, each

[bounded.finch](../../crates/wisp_orm/src/bounded.finch), [part.finch](../../crates/wisp_orm/src/part.finch), [ask.finch](../../crates/wisp_orm/src/ask.finch)

**What it does today.** `limit`, `atMost` or `fetchAll` has to be said. `only<Row>` reads fewer columns. `page` counts and skips, `part` goes on from a cursor, and `each` goes through a table by key.

**How its users use it.** Six `fetch`, three `first`, three `find`, one `only`, two `count` (one line). `part`, `page`, `each` and `fetchAll` have no user.

**Their workarounds.**

- **Reading one row takes a list.** Roost, five lines for one row ([accounts.finch:55](../../apps/roost/src/storage/accounts.finch#L55)):

  ```finch
  let found = Account.query().filter(...).only<Login>().revealing(Account.passwordHash())
      .limit(1).fetch(self.db)?
  return .ok(found.first.map { login in ... })
  ```

  `Only` has no `first`, and neither has `Sql<Row>`. In [rooms.finch:67](../../apps/roost/src/storage/rooms.finch#L67) the same is written although `Query.first` would do, so it is also hard to find.
- **A row is often found by a unique index that already has a name.** Roost finds a room by its code and has `Room.byCode()`, but only `upsert` takes it. `wisp_sessions` made a helper `one(key)` for the same ([lib.finch:37](../../crates/wisp_sessions/src/lib.finch#L37)).
- Folio reads one row or none in 13 places, with `sql.queryOptional`.
- **Folio reads every edit of a document into memory to look for a picture's name** ([unused_images.finch:94](../../apps/folio/src/storage/unused_images.finch#L94)). It compares each body with each hash.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `Room.objects.get(code=c)` | One line, throws if there are none or two. [`iterator()`](https://docs.djangoproject.com/en/stable/ref/models/querysets/) streams |
| Drupal | `loadByProperties(['code' => $c])` (from memory) | Always a list |
| Laravel | `Room::firstWhere('code', $c)`, `sole()` | One line |
| Rails | [`Room.find_by(code: c)`](https://guides.rubyonrails.org/active_record_querying.html) | One line. The guide warns that the row is arbitrary if several match |
| Spring | `Optional<Room> findByCode(String c)` | One declaration |
| Exposed | `Rooms.selectAll().where { … }.singleOrNull()` (from memory) | About as long as ours |
| Ecto | [`Repo.get_by(Room, code: c)`](https://ecto.hexdocs.pm/Ecto.Repo.html) | Raises if several match. `stream` needs a transaction |

**What THEIR users work around.**

- **Counting for page numbers.** Django's paginator always counts. People replace its count [with an estimate](https://pganalyze.com/blog/pagination-django-postgres) (s), [a time limit](https://hakibenita.com/optimizing-the-django-admin-paginator) (s) or a made-up number, and [a new ticket](https://code.djangoproject.com/ticket/37220) (s) asks for cursors. We have `part`.
- **Paging together with a join.** Hibernate reads all rows and cuts the page in memory, and [only warns](https://vladmihalcea.com/fix-hibernate-hhh000104-entity-fetch-pagination-warning-message) (s). We cannot get there, since relations are never joined.
- **Reading without a bound.** Rails has `find_each` because of it. None of the seven requires a bound.

**Verdict.** Improve in `wisp_orm`.

- `Room.find(db, by: Room.byCode(), code)`, and `first` on `Only` and `Sql`. The `Key` proves that an index was meant, which `find_by` does not. **S**, no RFC.
- Streaming: Finch's `withRows` now exists, so the way is open. Proposed RFC **"Reading rows one at a time"**, **M**. It must solve: which name says that a connection is held; that nothing else can use that connection meanwhile; any order, unlike `each`; `only` and `Sql<Row>` as well. It should be built only if it is measured to be simpler and faster than `each`.

## Aggregates and hand-written SQL

[ask.finch](../../crates/wisp_orm/src/ask.finch), [written.finch](../../crates/wisp_orm/src/written.finch)

**What it does today.** `count`, `exists`, `sum`, `least` and `most` for one table. Everything else is `Sql<Row>`: text with `?`, read into a struct by column name. A missing column is an error, also without rows.

**How its users use it.** Only the queue counts: twice, for waiting and failed jobs, in two statements ([queue.finch:72](../../crates/wisp_queue/src/queue.finch#L72)). `Sql<Row>` has no user.

**Their workarounds: the SQL of folio.** About 50 statements. Most are simple reads and writes that the ORM can say today. These it cannot:

| Statement | What it needs |
| --- | --- |
| [sharing.finch:33, 79, 89](../../apps/folio/src/storage/sharing.finch#L33) | `LEFT JOIN`, `UNION ALL`, `CASE` |
| [accounts.finch:62, 80, 109](../../apps/folio/src/storage/accounts.finch#L62), [credentials.finch:14](../../apps/folio/src/storage/credentials.finch#L14) | The same join four times, kept as a text `generationJoin` that is pasted in |
| [store.finch:142](../../apps/folio/src/storage/store.finch#L142) | `DISTINCT` over a join |
| [replication.finch:151](../../apps/folio/src/storage/replication.finch#L151) | A running sum, `SUM(size) OVER (...)` |
| [replication.finch:86](../../apps/folio/src/storage/replication.finch#L86) | The sum of two counts |
| [projections.finch:69](../../apps/folio/src/storage/projections.finch#L69) | An insert whose value comes from another table |
| [projections.finch:89](../../apps/folio/src/storage/projections.finch#L89) | An update that depends on the first of several rows |

All of the reads fit `Sql<Row>` as they are. The two writes fit `sql.exec`. There is no `GROUP BY` in folio at all.

`MAX(changed, ?)` ([store.finch:158](../../apps/folio/src/storage/store.finch#L158)) and "the newer one wins" ([facts.finch:96](../../apps/folio/src/storage/facts.finch#L96), [journal.finch:107](../../apps/folio/src/storage/journal.finch#L107)) were gaps when RFC 0001 was written. They are `raised(to:)` and `keep:` now.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `.values("kind").annotate(Count("id"))` | Short, with traps: see below |
| Drupal | `->groupBy('kind')->addExpression('COUNT(*)')` (from memory) | Close to SQL |
| Laravel | `->groupBy('kind')->selectRaw('count(*)')` (from memory) | Half SQL already |
| Rails | [`Job.group(:status).count`](https://guides.rubyonrails.org/active_record_querying.html) | The best one: answers with a dictionary |
| Spring | `@Query("select …")` | SQL in a string, as ours |
| Exposed | `.select(kind, kind.count()).groupBy(kind)` (from memory) | Typed |
| Ecto | [`group_by: j.kind, select: {j.kind, count()}`](https://ecto.hexdocs.pm/Ecto.Query.html) | Typed by a macro |

**What THEIR users work around.**

- **Wrong sums from joins.** [Django's own page](https://docs.djangoproject.com/en/stable/topics/db/aggregation/) warns that several aggregates together "will yield the wrong results", and its example counts 6 where there are 2 and 3. The [ticket](https://code.djangoproject.com/ticket/10060) is still open. An `order_by` also changes the groups silently.
- **Leaving the ORM for reports.** Discourse wrote [mini_sql](https://github.com/discourse/mini_sql), a small mapper of SQL to objects, for use beside Active Record. It is what `Sql<Row>` is.
- **Views**, so that a long query has a name. [Scenic](https://www.github.com/scenic-views/scenic) (s) adds versions of views to Rails' migrations. Folio's pasted `generationJoin` is the same need in small. With us, a model can probably read a view already, and `.run("CREATE VIEW …")` makes one. Not tried.

**Verdict.** Leave. Folio's evidence supports RFC 0001: its hard queries are beyond any builder. The dictionary of `group(:x).count` is attractive, but one place with two counts is not enough. Add an example with a view to the README. **S**, no RFC.

## Relations

[relations.finch](../../crates/wisp_orm/src/relations.finch)

**What it does today.** `HasMany`, `BelongsTo` and `ManyToMany` are values. They load for a whole list, in one or two statements for every 500 records. Reading a field never sends anything. `check` fails if the index is missing.

**How its users use it.** Nobody does, outside tests. Three foreign keys in roost ([store.finch:38, 42, 43](../../apps/roost/src/storage/store.finch#L38)) are used through filters.

**Their workarounds.** None. Folio's joins need columns of both sides in one row, so relations would not have helped there.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `Bird.objects.prefetch_related("nests")` | Also nested. Without it, `bird.nests` is lazy |
| Drupal | `$node->get('field_x')->referencedEntities()` (from memory) | Lazy |
| Laravel | `Bird::with('nests')` | Lazy by default, can be forbidden |
| Rails | `Bird.includes(:nests)` | Lazy by default, `strict_loading` forbids it |
| Spring | `@EntityGraph` or `join fetch` | Lazy, and fails once the session is over |
| Exposed | `Bird.all().with(Bird::nests)` | Lazy inside a transaction, an error outside |
| Ecto | `Repo.preload(birds, :nests)` | Explicit, as ours. An unloaded relation is a marker value |

**What THEIR users work around.** This is where lazy designs cost most.

- **`LazyInitializationException`, and the setting that hides it.** Spring Boot keeps the session open while the page is drawn, and warns about it at start. Many call that [an anti-pattern](https://vladmihalcea.com/the-open-session-in-view-anti-pattern/) (s). A [request in 2025](https://github.com/spring-projects/spring-boot/issues/47547) to turn it off was declined shortly before 4.0. The same code works in a controller and fails in a message handler.
- **Exposed has the same in Ktor.** A user's relation was read [while the reply was being written](https://slack-chats.kotlinlang.org/t/484190/i-set-up-a-many-to-many-relationship-just-like-they-descripe?t=v2) (s), after the transaction had ended. The advice is to copy into a data class first.
- **Tools that find N+1.** See [Meter](#meter-and-finding-slow-queries).
- **Relations to "any" table.** GitLab's rule is to ["always use separate tables"](https://docs.gitlab.com/development/database/polymorphic_associations/), because no foreign key can guard them.
- **Two lists at once** multiply rows in Hibernate or fail with [MultipleBagFetchException](https://vladmihalcea.com/hibernate-multiplebagfetchexception) (s).

**Verdict.** Leave. This is the strongest part of the design. Do not add lazy fields or polymorphic relations. The newest few children for each parent stays in RFC 0001's list until a user needs it.

## Writing: insert, save, upsert, Change

[model.finch](../../crates/wisp_orm/src/model.finch), [upsert.finch](../../crates/wisp_orm/src/upsert.finch), [change.finch](../../crates/wisp_orm/src/change.finch)

**What it does today.** `insert`, `insertUnlessTaken`, `upsert` with a winner, `update` with changes such as `plus` and `raised`, and batches of 500. `save` writes all columns of one row.

**How its users use it.** Nine `update`, six `delete`, four `insertUnlessTaken`, three `insert`, one `upsert`, no `save`.

**Their workarounds.**

- **"Only if nobody changed it" is written by hand, three times.** `wisp_sessions` keeps a `revision` ([lib.finch:67](../../crates/wisp_sessions/src/lib.finch#L67)), 15 lines with its loop:

  ```finch
  let count = self.one(key).filter(SessionRow.revision().equals(row.revision))
      .update(self.db, [SessionRow.data().to(data), SessionRow.revision().to(row.revision + 1)])
  ```

  The queue compares `token` and `attempts` ([queue.finch:132](../../crates/wisp_queue/src/queue.finch#L132)), and the timetable compares `slot` ([timetable.finch:74](../../crates/wisp_queue/src/timetable.finch#L74)). All three are right. Forgetting the filter or the `+ 1` would be silent.
- **Nobody calls `save`.** RFC 0001 names its danger: it writes all columns and can undo someone else's change.
- **Which unique index refused?** An insert can ask with `insertUnlessTaken`, which roost does twice. An `update` cannot. It gives `.constraint` with a text, and `wisp` answers 409 with "that conflicts with something already saved" ([abort.finch:158](../../crates/wisp/src/abort.finch#L158)). The `patch` example in our own README has this: a taken name cannot be shown beside its field. RFC 0003 of `wisp` covers only the insert.
- Folio counts first and then inserts, in two places ([accounts.finch:42](../../apps/folio/src/storage/accounts.finch#L42), [credentials.finch:63](../../apps/folio/src/storage/credentials.finch#L63)). That is safe there, since one write at a time runs. Copied into a program on PostgreSQL it would be a race.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `bird.save(update_fields=["name"])` | `save()` writes all fields. No version column built in |
| Drupal | `$entity->save()` | Hooks run on each. Not looked up further |
| Laravel | `$bird->save()` | Writes only changed fields. No version column found in the pages read |
| Rails | a column `lock_version`, then `bird.save` | [Automatic](https://guides.rubyonrails.org/active_record_querying.html), throws `StaleObjectError` |
| Spring | [`@Version Long version`](https://docs.spring.io/spring-data/relational/reference/jdbc/entity-persistence.html) | Automatic, also on delete |
| Exposed | assign inside a transaction | Written later, at the end or before the next query |
| Ecto | [`optimistic_lock(:version)`](https://ecto.hexdocs.pm/Ecto.Changeset.html), `unique_constraint(:name)` | Both explicit. A taken name becomes an error of the field |

**What THEIR users work around.**

- **Saving all fields.** Django's [ticket 27017](https://code.djangoproject.com/ticket/27017) asked why, and was closed as a usage question. `update_or_create` [overwrote changes of others](https://code.djangoproject.com/ticket/26804) (s) until it was fixed. [django-concurrency](https://github.com/saxix/django-concurrency) (s) adds a version field.
- **Rules that a database cannot keep.** Rails' check for uniqueness races, and [active_record_doctor](https://raw.githubusercontent.com/gregnavis/active_record_doctor/master/README.md) looks for such checks without an index. Ecto names its own version `unsafe_validate_unique`.
- **Callbacks that do not run.** Laravel says that [mass updates fire no events](https://laravel.com/docs/eloquent). Rails' `insert_all` [skips validations and callbacks](https://dev.to/pimp_my_ruby/performance-guide-to-create-100k-records-in-less-than-3s-using-ruby-on-rails-3k07) (s), and [activerecord-import](https://www.github.com/zdennis/activerecord-import) (s) exists partly to run validations. We have no callbacks, so nothing can be skipped.

**Verdict.** Improve.

- `row.copy(data: data).save(db, ifSame: SessionRow.revision())` answers with false if the row changed, and raises the number. It is explicit, and an answer instead of an exception. **S**, `wisp_orm`, no RFC.
- Which index refused: part of the RFC under [Transactions](#transactions-locks-and-the-driver), since the driver has to say it.

## Input and secret columns

[input.finch](../../crates/wisp_orm/src/input.finch), [secret.finch](../../crates/wisp_orm/src/secret.finch)

**What it does today.** `Input<Bird>` takes from a JSON body only the columns that the program names, with rules, and gives a record or changes. A `SecretColumn` is not a field of the model, so it cannot get into a reply.

**How its users use it.** One secret column, roost's `password_hash` ([accounts.finch:26](../../apps/roost/src/storage/accounts.finch#L26)). Nobody uses `Input`. All read requests with `req.read` or `req.readForm` of `wisp_input` ([rooms_api.finch:31](../../apps/roost/src/web/rooms_api.finch#L31), [pages.finch:34](../../crates/wisp_cli/starter/src/pages.finch#L34)).

**Their workarounds.**

- For the secret column roost needs a second struct `Login` of five lines. That is as intended.
- `Input` reads only JSON, and the starter has a form. So the first thing a new user sees is the other way. There are two ways to read a request, and no text says when to use which.
- `take` decodes the whole body again for every column ([input.finch:51](../../crates/wisp_orm/src/input.finch#L51)). The work is the number of columns times the size of the body. Read, not measured. The limit on the body keeps it small.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `ModelForm` with `fields = ["name"]` | Reads, checks and saves. Tied to forms |
| Drupal | the form of the entity | Generated. Heavy |
| Laravel | `#[Fillable]` and `$request->validate([...])` | Two lists of names. Unlisted fields are dropped silently unless told otherwise |
| Rails | `params.expect(bird: [:name])` | Since 8.0. Answers 400 to malformed input |
| Spring | a DTO and a mapper | Most code |
| Exposed | a data class, copied by hand | Same |
| Ecto | `cast(bird, params, [:name])` | The model for `Input` |

**What THEIR users work around.**

- **DTOs and generated mappers.** [MapStruct](https://mapstruct.org/documentation/1.6/reference/html) (s) exists because mapping by hand is "tedious and error-prone". It is a remedy for objects that cannot leave their session.
- **The same data described several times.** [Spatie's laravel-data](https://spatie.be/docs/laravel-data/v4/introduction) promises that "you only need to describe your data once", in place of a request, a resource and a DTO. It is good evidence for our goal: people want one description.
- **Silently dropped fields.** Laravel added a switch to make them an error, and [`shouldBeStrict`](https://laravel-news.com/shouldbestrict) (s) turns on that and two more. We refuse unknown fields from the start.

**Verdict.** Leave secret columns. For `Input`, first find out whether it earns its place beside `wisp_input`:

- read the body once. **S**, no RFC;
- let it start from the same `Fields` that `req.read` and `req.readForm` use, so that forms work too, or say in both READMEs when to use which. **S to M**. An RFC only if the two are to become one.

## Transactions, locks and the driver

Finch's [sql.finch](../../../finch-lang/stdlib/sql/sql.finch), [sqlite.finch](../../../finch-lang/stdlib/sqlite/sqlite.finch), [messages.finch](../../../finch-lang/stdlib/postgres/messages.finch), [packets.finch](../../../finch-lang/stdlib/mysql/packets.finch)

**What it does today.** `sql.withTransaction(db) { tx in … }` commits on `.ok` and rolls back on `.err`. Using `db` inside the block is an error, and so is a second transaction. Only a single SQLite connection has `withSavepoint`. The ORM adds nothing.

**How its users use it.** Two in crates ([timetable.finch:73](../../crates/wisp_queue/src/timetable.finch#L73), [pages.finch:39](../../crates/wisp_cli/starter/src/pages.finch#L39)), four in folio. Nobody locks rows or chooses an isolation level.

**Their workarounds.**

- **Functions that need a transaction cannot start one**, because the caller might have one. So the ORM asks in comments: "Wrap it in `sql.withTransaction`", at `insertAll`, `upsertAll` and `ManyToMany.set` ([model.finch:97](../../crates/wisp_orm/src/model.finch#L97), [upsert.finch:27](../../crates/wisp_orm/src/upsert.finch#L27)). Nothing checks it. `Timetable.tick` does start one, so it fails inside another.
- **Folio wraps the whole database to know whether it is inside one**, with a flag `hasTurn` ([turns.finch](../../apps/folio/src/storage/turns.finch), 49 lines).
- **Folio rings a bell after the commit** ([journal.finch:83](../../apps/folio/src/storage/journal.finch#L83)): `if result.isOk { journal.beacon.ring() }`. One line, because `withTransaction` returns a value. No hook is needed.
- **The queue takes jobs without locks**: it reads eight and tries to claim each in turn ([queue.finch:107](../../crates/wisp_queue/src/queue.finch#L107)). At most nine statements for one job. It works on all three databases.
- **A deadlock cannot be told from other errors.** PostgreSQL's classes 25 and 40 and MySQL's 1205 all become `.transaction(text)`, as does a failed `COMMIT` or a nested transaction. A retry would have to read English text.
- **A pool on `:memory:` does not check foreign keys.** [pool.finch:150](../../../finch-lang/stdlib/sqlite/pool.finch#L150) returns before it sets them. Finch's guide promises the check only for files, and `finch-issues` mentions this under number 1. Roost sets the pragma itself ([store.finch:18](../../apps/roost/src/storage/store.finch#L18)). The tests of the ORM use a file "because a pool in memory does not check references". The tests of the starter do neither, so a project made with `wisp new` tests without foreign keys.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `with transaction.atomic():` | [Nests by savepoints](https://docs.djangoproject.com/en/stable/topics/db/transactions/). `durable=True` refuses to be nested. `on_commit` |
| Drupal | `$tx = $db->startTransaction();` | [Commits when the variable goes out of scope](https://classic.drupal.org/node/2894375). Easy to get wrong |
| Laravel | `DB::transaction(fn, attempts: 5)` | [Retries deadlocks](https://laravel.com/docs/database) |
| Rails | `Bird.transaction do` | An inner one joins the outer one, unless `requires_new` |
| Spring | `@Transactional` | Invisible at the call. Locks with [`@Lock`](https://docs.spring.io/spring-data/jpa/reference/jpa/locking.html) |
| Exposed | `transaction { maxAttempts = 3 }` | [An inner one shares the outer one](https://www.jetbrains.com/help/exposed/transactions.html), savepoints by a setting |
| Ecto | `Repo.transact(fn -> … end)` | An inner one only runs its function. [The docs advise against nesting](https://ecto.hexdocs.pm/Ecto.Repo.html) |

**What THEIR users work around.**

- **An inner transaction that seems to roll back.** In Rails, a rollback raised in a joined inner block is [caught there, and the outer one commits](https://api.rubyonrails.org/classes/ActiveRecord/Transactions/ClassMethods.html) (s). So joining silently is the wrong design. With savepoints, or an error as today, this cannot happen.
- **Jobs that start before the commit.** Laravel has [`afterCommit`](https://laravel.com/docs/queues) (s) for this, off by default, and there were packages before. Rails has [after_commit_everywhere](https://www.rubydoc.info/gems/after_commit_everywhere/1.1.0) (s). Our queue is in the same database, so a job is part of the transaction.
- **A second language for transactions.** `Ecto.Multi` describes the steps as data. [One team](https://techblog.thescore.com/2023/05/01/repo-transact/) found it "very noisy" and wrote a small function `transact` instead. Ecto 3.13 took that in [(s)](https://elixirforum.com/t/seeking-thoughts-on-advantages-of-the-repo-transact-pattern-vs-disadvantages-i-ve-read-about-ecto-multi/61733). It is what `sql.withTransaction` already is.

**Verdict.** Improve in Finch's `sql`. **M.** Proposed RFC in Finch: **"Nested transactions and the causes of SQL errors"**. It must solve:

- a savepoint on every executor, so that a function may ask for "all or nothing" without knowing its caller. A failed inner block undoes only itself, and its error is a value that cannot be swallowed unseen;
- a way to demand the outermost one, like `durable`;
- an error case of its own for "try again" (deadlock, serialization, lock timeout), and perhaps `attempts:`. The block then runs several times, so it must be said that it may not send mail;
- the name of the constraint, or its columns, in `.constraint`. PostgreSQL has a field for it that `parseErrorResponse` skips. Then `wisp_orm` can match it with a declared `Key`, and `wisp` with a field of the form;
- the isolation level, at least for "read everything at one moment".

Foreign keys on `:memory:` should be a small change in Finch, as `finch-issues` number 1 already suggests. **S.**

Not now: a typed `FOR UPDATE SKIP LOCKED`. The queue does without and nobody measured a problem. `Sql.fetchAll` can send it. No `Multi`, and no hook after the commit.

## Migrations and schema

[schema.finch](../../crates/wisp_orm/src/schema.finch), [migrations.finch](../../crates/wisp_orm/src/migrations.finch), [builtins.finch](../../crates/wisp_cli/src/builtins.finch)

**What it does today.** A migration is a name and a list of steps as values. Most can be undone without writing how. Several servers may start at once. The commands are `migrate`, `migrate:status`, `migrate:sql` and `migrate:undo`.

**How its users use it.** Four migrations: queue, sessions, roost and starter. All only create tables. Nobody has changed a table yet, so the steps for that have no evidence from users.

**Their workarounds.**

- **Nothing compares the model with the table.** Names and types are repeated by hand ([accounts.finch:10](../../apps/roost/src/storage/accounts.finch#L10) and [store.finch:28](../../apps/roost/src/storage/store.finch#L28)). A wrong one is found by the first statement that uses it. For a `SecretColumn` the README says that "only the database notices a wrong name". Whether a field may be null, and whether `byName()` really has a unique index, is found out last.
- **"Never change one that was used"** is a comment in roost ([store.finch:24](../../apps/roost/src/storage/store.finch#L24)) and in the package. The table of migrations holds only the name and the run ([migrations.finch:161](../../crates/wisp_orm/src/migrations.finch#L161)), so an edited one goes unnoticed.
- **Every migration runs in a transaction**, except on MySQL ([migrations.finch:223](../../crates/wisp_orm/src/migrations.finch#L223)). So `CREATE INDEX CONCURRENTLY` is impossible, even through `.run`: PostgreSQL [refuses it in a transaction](https://www.postgresql.org/docs/current/sql-createindex.html). An ordinary index stops all writes to the table meanwhile. Rebuilding a SQLite table is impossible too, since [that begins with turning foreign keys off](https://www.sqlite.org/lang_altertable.html), which has no effect inside one.
- **There is no step to change a column**, neither its type nor whether it may be null.
- **An index has no direction and no condition** ([schema.finch:80](../../crates/wisp_orm/src/schema.finch#L80)). But the README tells users of `part` to make one "in the same directions". For a list in mixed directions that needs `.run`. The queue empties `only_one` when a job is given up, so that its unique index lets the next one in ([queue.finch:154](../../crates/wisp_queue/src/queue.finch#L154)). On SQLite and PostgreSQL a partial index could say that.
- `migrate:sql` prints every migration there ever was, not those that are waiting ([builtins.finch:52](../../crates/wisp_cli/src/builtins.finch#L52)).
- `serve` does not migrate and does not notice that it should have.
- **Folio brings its old database up to date by hand**, 116 lines ([migration.finch](../../apps/folio/src/storage/migration.finch)). It renames tables, creates new ones and copies through Finch code. Our steps are only SQL. A step that runs code was never asked for otherwise.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `makemigrations`, `migrate` | Generated from the model. [`--check`, `--plan`](https://docs.djangoproject.com/en/stable/ref/django-admin/), squashing |
| Drupal | `hook_update_N()` and an update of the entity (from memory) | Code by hand |
| Laravel | `$table->unique('email')->online();` | [`--pretend`](https://laravel.com/docs/migrations), `schema:dump --prune` |
| Rails | `add_index …, algorithm: :concurrently` | [`where:` and `order:`](https://api.rubyonrails.org/classes/ActiveRecord/ConnectionAdapters/SchemaStatements.html), `disable_ddl_transaction!`, a dump of the schema |
| Spring | none; Flyway or Liquibase | Files of SQL |
| Exposed | [`statementsRequiredForDatabaseMigration`](https://www.jetbrains.com/help/exposed/migrations.html) | Compares table and code. Can propose drops |
| Ecto | [`create index(…, concurrently: true)`](https://ecto-sql.hexdocs.pm/Ecto.Migration.html) | Also `where:`, directions, check constraints |

**What THEIR users work around.**

- **Migrations that stop a running site.** [strong_migrations](https://raw.githubusercontent.com/ankane/strong_migrations/master/README.md) refuses about two dozen steps in Rails until somebody confirms them: an index that is not concurrent, a changed type, a renamed column, `NOT NULL` on an existing column, a foreign key that is checked at once. Ecto has [excellent_migrations](https://github.com/Artur-Sulej/excellent_migrations) (s) and Laravel [a copy](https://packagist.org/packages/parsaaftabi/laravel-strong-migrations) (s). It also recommends a short lock timeout, so that a waiting migration does not hold up everybody behind it.
- **Moving data inside migrations.** Rails [now advises against it](https://guides.rubyonrails.org/active_record_migrations.html) and names a separate gem. strong_migrations wants batches, pauses and no transaction.
- **The database and the models drift apart.** active_record_doctor has 16 checks for it, among them missing indexes, missing `NOT NULL` and tables that do not exist.
- **Changing the schema automatically at start.** Exposed's `createMissingTablesAndColumns` is [deprecated](https://jetbrains.github.io/Exposed/api/exposed-jdbc/org.jetbrains.exposed.v1.jdbc/-schema-utils/create-missing-tables-and-columns.html) (s) in favour of statements to review and Flyway.
- **Old migrations pile up.** Laravel and Rails replace them by a dump, Django squashes. Ours are few.

**Verdict.** Add, in `wisp_orm` and `wisp_cli`. Two RFCs, since the first can be built alone.

- Proposed RFC **"Checking models against the database"**, **M**. It must solve:
  - `Bird.check(db)` for a test: every field and declared column is there, secret ones too; the kind fits; null is allowed exactly where the field is optional; the key and each named `Key` have a unique index;
  - what it says of columns that the model does not have, which are normal while a new version is rolled out;
  - a command that ends with an error if migrations are waiting, and what `serve` does then;
  - a mark of a migration's content, so that an edited one is noticed;
  - it proposes nothing and changes nothing. Generated migrations can contain drops.
- Proposed RFC **"Migrations while people are working"**, **M**. It must solve:
  - a migration of a single step outside a transaction, and what is recorded if it fails half-way;
  - indexes that are concurrent, have directions, or a condition where the database knows one;
  - changing a column, with the rebuild on SQLite, which must not delete rows that point at the table;
  - a short wait for locks;
  - printing only what is waiting;
  - whether dangerous steps have to be confirmed. That is a list for PostgreSQL first, and most programs here use SQLite.

## Meter and finding slow queries

[meter.finch](../../crates/wisp_orm/src/meter.finch)

**What it does today.** `Meter` is a database around another one. It counts statements and can refuse a text that comes too often. `HasMany.check` finds a missing index. `text()` shows the SQL of a query.

**How its users use it.** One test of `wisp_sessions` checks the number of statements of each operation ([databases.finch:87](../../crates/wisp_sessions/tests/databases.finch#L87)). Roost, folio and the starter do not use it.

**Their workarounds.**

- None for N+1.
- **No way to see a slow statement.** `Meter` holds no times. Neither the drivers nor `wisp.observe` report how long a statement took. `req.timed` measures only what is wrapped by hand.
- **Plans are checked by reading.** Folio's comment about the range and the index is knowledge that no test guards. RFC 0001 lists a helper with `EXPLAIN` as a future possibility.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | [`assertNumQueries(2)`](https://docs.djangoproject.com/en/stable/topics/testing/tools/), `.explain()` | Both built in |
| Drupal | Not looked up | |
| Laravel | [`DB::listen`, `whenQueryingForLongerThan(500, …)`](https://laravel.com/docs/database) | Times for each statement and for a request |
| Rails | [`assert_queries_count`](https://guides.rubyonrails.org/testing.html), `.explain`, `strict_loading` | Built in |
| Spring | Hibernate's statistics | Counts only with add-ons |
| Exposed | Not looked up | |
| Ecto | [telemetry for every query](https://ecto.hexdocs.pm/Ecto.Repo.html) | Waiting, running and decoding apart |

**What THEIR users work around.**

- **[Bullet](https://raw.githubusercontent.com/flyerhzm/bullet/main/README.md) watches relations, [Prosopite](https://raw.githubusercontent.com/charkost/prosopite/main/README.md) watches statements.** Prosopite was written because of false alarms and misses in Bullet. It looks for the same text from the same place in the code. `Meter` is of the second kind, and sees hand-written SQL too. Prosopite is finer: ours cannot tell a loop from two honest uses of one text, so `repeats` has to be guessed.
- **Counting statements in tests** is what Java people add with [datasource-proxy](https://vladmihalcea.com/how-to-detect-the-n-plus-one-query-problem-during-testing/) (s) and similar. We have it.

**Verdict.** Improve, in `wisp_orm` and `wisp.observe`.

- The time that each text took in all, in `Meter.statements()`, so that `ServerTiming` or the log can show the time in the database. **S**, no RFC.
- `meter.scans()`: run `EXPLAIN` for each text it saw, and name those that read a whole table. It fits the goal "hard to be O(n²)", and would have found `startsWith`. The three outputs differ, small tables are scanned rightly, and `Meter` keeps no values that a plan may need. **M.** Put it into the RFC "Checking models against the database", since both are checks for a test.

## Tests, factories and seeds

There is no module for this. Databases in tests come from `sqlite.openPool(":memory:", …)`, `tempfile`, and `sql.MockSqlDb`.

**What it does today.** Nothing in the package helps with tests. Each test opens an empty SQLite and runs the migrations. Test data are ordinary structs with defaults, and their `insert`.

**How its users use it.**

| Tests of | Database |
| --- | --- |
| roost ([app_tests.finch:20](../../apps/roost/src/app_tests.finch#L20)), starter ([app_tests.finch:9](../../crates/wisp_cli/starter/src/app_tests.finch#L9)), folio | `:memory:`, new for each test |
| queue ([queue_tests.finch:44](../../crates/wisp_queue/src/queue_tests.finch#L44)) | a file in a temporary folder |
| `tests/` of ORM, queue and sessions | a file, and PostgreSQL and MySQL if two variables are set |

**Their workarounds.**

- **Running the same test on three databases is copied five times**: [databases.finch:467](../../crates/wisp_orm/tests/databases.finch#L467), [saving.finch:328](../../crates/wisp_orm/tests/saving.finch#L328), [uuids.finch:165](../../crates/wisp_orm/tests/uuids.finch#L165), [queue](../../crates/wisp_queue/tests/databases.finch#L75), [sessions](../../crates/wisp_sessions/tests/databases.finch#L97). Each has a function `port` and a test for each of the three databases, about 35 lines, with password and names inside.
- **Tables are cleaned with a list of names**, also five times: `for table in ["wisp_jobs", "wisp_beats", "wisp_migrations"] { … DROP TABLE IF EXISTS … }`. All tests of a server share one database, so each package chooses table names that must not meet another's.
- **A program of a user on PostgreSQL** would have to write all this again. The package offers nothing.
- **No factories are needed.** A helper is a function: `somebody(site, "ada")` in roost signs up through the real API in four lines. A struct with defaults and `copy` does what a factory does.
- **Seeds**: nobody has any. A command of `wisp_cli` can call `upsertAll`.

**The same thing in the seven.**

| Framework | One line | Better or worse |
| --- | --- | --- |
| Django | `class T(TestCase)` | [Two nested transactions, rolled back](https://docs.djangoproject.com/en/stable/topics/testing/tools/). `setUpTestData` once for a class |
| Drupal | `$this->installEntitySchema('node')` | [Tables installed by hand](https://www.drupal.org/docs/develop/automated-testing/phpunit-in-drupal/setup-tasks-in-kernel-tests) (s) in each test |
| Laravel | `use RefreshDatabase;` `User::factory()->create()` | [Transaction for each test](https://laravel.com/docs/database-testing), factories, [seeders](https://laravel.com/docs/seeding) |
| Rails | `fixtures :all` | [YAML files, transaction for each test](https://guides.rubyonrails.org/testing.html). Foreign keys are switched off while loading |
| Spring | `@Transactional` on a test | [Rolled back](https://docs.spring.io/spring-framework/reference/testing/testcontext-framework/tx.html). Can pass where the program fails |
| Exposed | nothing built in found | Testcontainers or H2 |
| Ecto | `Sandbox.checkout(Repo)` | [A transaction owned by the test](https://ecto-sql.hexdocs.pm/Ecto.Adapters.SQL.Sandbox.html), also for tests that run at once |

**What THEIR users work around.**

- **Factories that make too much.** With factory_bot one `create(:comment)` can [make ten records](https://evilmartians.com/chronicles/testprof-2-factory-therapy-for-your-ruby-tests-rspec-minitest), and in the example of that article factories took about 85% of the time. The remedy is test-prof, a set of tools to find that. The advice is to leave optional relations out and share common records.
- **Ecto's guide needs no library.** It [shows a module of plain functions](https://ecto.hexdocs.pm/test-factories.html) "without relying on third-party projects". Ours is the same without the module.
- **A test inside a transaction is not the real thing.** Django does not run `on_commit` there and cannot test locks. Spring warns that a test can pass although the program would fail, because nothing was flushed, and that another thread writes outside it. Our servers use several tasks and connections, so rollback for each test would often not fit.
- **Another database in tests than in production.** A Kotlin developer reports trouble with [H2 and Flyway](https://slack-chats.kotlinlang.org/t/27123291/hi-i-have-a-test-problem-i-m-not-sure-what-channel-is-most-r) (s). A better habit is one server for all tests and [one database for each test](https://jadarma.github.io/blog/posts/2024/03/parallel-integration-tests-with-ktor) (s).
- **Seeds that are run twice.** Laravel's page says nothing about it. With `upsertAll` it does no harm.

**Verdict.** Add a small helper, and no factories, fixtures or seed classes. **S to M.** Proposed RFC **"Tests against real databases"**. It must solve:

- one call that gives a test an empty, migrated database: `testing.fresh(migrator()) { db in … }`, on SQLite with foreign keys checked;
- the same test on PostgreSQL and MySQL when they are there, with a visible note when they are not. Today a missing server passes silently;
- a database of its own for each test on a server, so that tests may run at once and no names have to be listed;
- where it lives: in `wisp_orm` it needs all three drivers, which the package does not import today. A crate `wisp_testing` avoids that.

## Gaps, in order

| # | Gap | Where | Size | RFC |
| --- | --- | --- | --- | --- |
| 1 | `Instant` compares and sorts wrongly, and needs `columns()` by hand | `wisp_orm` | S to M | "Times in a database". The wrong order is a bug and should be refused or repaired at once |
| 2 | Model and table are never compared, waiting migrations go unnoticed, no test for plans | `wisp_orm`, `wisp_cli` | M | "Checking models against the database" |
| 3 | No nesting on all databases, no reason to retry, no name of the constraint | Finch `sql`, then `wisp_orm` and `wisp` | M | "Nested transactions and the causes of SQL errors" |
| 4 | Migrations cannot leave the transaction, change a column or make a better index | `wisp_orm` | M | "Migrations while people are working" |
| 5 | Every package writes its own way to test on a real database | new crate | S to M | "Tests against real databases" |
| 6 | Rows one at a time | `wisp_orm` | M | "Reading rows one at a time", only if measured to be better |

**Too small for an RFC**

- `find(db, by: Room.byCode(), code)`, and `first` on `Only` and `Sql`.
- `save(db, ifSame: SessionRow.revision())`.
- Times in `Meter.statements()`.
- `migrate:sql` for waiting migrations only.
- In the README: how many values `among` takes, a model over a view, and when to use `Input` or `wisp_input`.

**Simply bugs**

- `Instant`: wrong order and wrong comparisons.
- `startsWith` reads the whole table on SQLite.
- Finch: a pool on `:memory:` does not check foreign keys. It is known, and the guide promises it only for files.
- `Input.take` decodes the body again for each column.

**Confirmed as right by the troubles of others**: no lazy loading, no change tracking, no hidden filters, no callbacks, no soft deletion, no factories, a required bound, and SQL for joins and reports.

## Not verified

- **Search results.** Pages marked (s) were not opened. What is said of them rests on a summary of a search. Opened pages were read through a tool that answers questions about them, so short quotes should be checked before they are used elsewhere.
- **From memory**: the cells marked so, and that Django got composite keys in 5.2. Lines of code without a link in the tables are illustrations of common use, and were not run or checked against today's documentation.
- **Drupal** is covered least. Its Entity API page is only an index, and the page on transactions says nothing of savepoints.
- **Laravel's page on the query builder** could not be read. That Laravel has no version column means only that I found none.
- **`startsWith`** was judged by the plan of the same SQL in SQLite 3.54, not through `wisp_orm`. PostgreSQL and MySQL were not looked at.
- **Not run, only read**: the cost of `Input.take`, a long list in `among`, a model over a view, `SKIP LOCKED` through `Sql.fetchAll`, and that a changed migration goes unnoticed.
- **The gaps rest on seven models**, all written by people who know the package. Nobody has yet changed a table with a migration or used relations in a program, so those verdicts lean on other frameworks.
- Sizes are estimates.

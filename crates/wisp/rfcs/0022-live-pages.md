# RFC 0022: Pages that stay up to date, on every server

**Status:** Postponed. Proposed on 27 December 2026, and Ryan decided the same day not to build it yet. Ways to make Elm, and maybe Astro, work better with `wisp` are to be explored first, at a later time. Nothing of it is built. *Today* means `0c94ed4` with Finch `faff64f5`. Code marked `ignore` shows the proposal.

## Summary

Somebody saves a sighting on one server, and the open pages of the others show it at once. This proposes a small crate `wisp_live` on top of `wisp_orm` and Finch's `pubsub`. **The news between servers is never the content. It only says "look again"**, and each page then reads the database, where the truth is.

```finch,ignore
enum News: Encode { case sightings; case room(id: uuid.Uuid) }
let live = wisp_live.Live<News>.hearing(pool)

// Whoever changes something says so, in the same transaction:
sql.withTransaction(db) { tx in
    sighting.insert(tx)?
    return live.tell(tx, [.sightings])
}

// A page that follows:
.get("/sightings/live") { req in
    live.page(req, [.sightings], stillAllowed: { doors.mayRead(req) }) {
        .ok(list(latest(db).orAbort()?).render())
    }
}
```

## Motivation

With one server, an actor with the outboxes of all who are present is enough. With two, half of the visitors see nothing until they load the page again.

`pubsub` of Finch already carries news between servers over PostgreSQL or Redis, and says when some may be missing. A program can use it today without this crate. What then remains is this, and each line is easy to get wrong:

| | By hand today |
| --- | --- |
| SQLite and MySQL | They cannot tell anybody. The starter uses SQLite, so its pages could not follow |
| Losing the right to read | [RFC 0011](0011-answers-in-pieces.md) asks the guard only when a stream of events opens. Whoever is signed out goes on reading |
| Ten changes while a page is being sent | Ten reads of the database, for one page that shows only the last |
| A page that comes back | Gets everything again, even if nothing changed |
| What to read | "Everything after the last id I saw" is the usual advice, and **it loses rows**. See below |

**Why now, when [RFC 0012](0012-conversations.md) said no?** It turned down a hub, since folio and roost would not use one, and wanted to see a third program that only says "tell everybody on this topic". That has not changed: **neither app here would use this.** Folio's servers do not share a database, and roost runs on one server. Two things are different. `pubsub` now answers what happens while a line is down, which 0012 left open. And with "look again" instead of messages, a library no longer has to promise anything about messages. The first user would be the starter, whose list of sightings then follows. Whether that is enough is question 1.

### Asking for what came after an id

A database hands out ids when a row is written, not when it is committed. If 7 is committed before 6, a page that has seen 7 never asks for 6. In a test with eight writers on PostgreSQL, a page that asked every millisecond saw 3,966 and 3,961 of 4,000 rows. **The rest never came.** With slower transactions it is probably worse.

Our own example under "Events" in RFC 0011 does this, and Phoenix advises it. So the rule here is another one: **read what the page shows, such as the newest fifty, and not what is new.**

## Guide-level explanation

### Saying that something changed

- **`tell` stands in the transaction of the change.** It goes out with the commit. After a rollback nobody hears it. Outside a transaction it also works, but if the server dies between the two, pages stay old until the next change.
- **It carries no content**, so nobody can get to see what they may not, no size matters, and hearing it twice does no harm.
- **What can be followed is an enum**, so a misspelt name does not compile.
- Whoever changes the tables in another way, by hand or in a migration, tells nobody.

### A page that follows

`live.page` answers with server-sent events. It sends what the block returns, at once and again after each change.

```js
const news = new EventSource("/sightings/live");
news.onmessage = ({ data }) => { document.querySelector("#sightings").innerHTML = data; };
news.addEventListener("over", () => news.close());
```

Send HTML made with the package `html`, which escapes what people wrote, or JSON.

- **Many changes in a short time are one look.** While a page is being sent, further changes wait together.
- **The same twice is sent once.** Each event has a digest as its id. A browser that comes back names the last one and gets nothing if that is still right.
- **`stillAllowed` is asked again and again**, as in `converse`. After a refusal the page gets `over` and stays away.
- **If the database is away**, the stream ends and the browser comes back after 1 to 5 seconds, chosen at random, so that not all come at once.

### In a conversation

```finch,ignore
live.following([.room(id: room)], { talk.outbox.push(.lines(newest(db, room)), over: isLines) }) {
    while case let .some(.say(text)) = talk.next() {
        sql.withTransaction(db) { tx in
            Line(room: room, text: text).insert(tx)?
            return live.tell(tx, [.room(id: room)])
        }
    }
}
```

The page gets the newest fifty lines each time and leaves out those it knows, by id. If it knows none of them, it was away for long and shows them as a new start.

### What this is not for

- **Things that nobody saves**, such as "Ada is typing". Use `pubsub` itself.
- **Who is here.** That needs signs of life from each server. `Roster` of `wisp_cluster` does it.
- **Servers that go on working while cut off.** They have no common database. That is `wisp_cluster`.
- **Work that must be done.** That is a job.

## Reference-level explanation

```finch,ignore
pub struct Live<News: Encode & Send> { … }
impl<News: Encode & Send> Live<News> {
    pub static func hearing<M: pubsub.MessageSource & Send>(_ source: M) -> Live<News>       // PostgreSQL
    pub static func polling<DB: sql.SqlExecutor & Send>(_ db: DB) -> Live<News>              // SQLite and MySQL
    pub func tell<DB: sql.SqlExecutor>(_ db: DB, _ news: [News]) -> Result<Void, sql.SqlError>
    pub func follow(_ news: [News], _ look: () -> Result<Bool, wisp.Abort>) -> Result<Void, wisp.Abort>
    pub func following<T>(_ news: [News], _ look: (() -> Void) & Send, _ body: () -> T) -> T
    pub func page(_ req: wisp.Request, _ news: [News], stillAllowed: …, _ show: () -> Result<String, wisp.Abort>) -> wisp.Reply
}
pub func migrations() -> [wisp_orm.Migration]      // only for `polling`
```

`page` and `following` are made of `follow`.

### The one rule

**`follow` looks at the start, after every change, and after every moment in which a change could have been missed.** `pubsub` reports such moments as `.refresh`. The first look comes only after the database has confirmed that it listens, so nothing falls between looking and listening.

One task hears the news and sets a mark. The other waits for the mark, removes it and looks. A change during a look sets it again. So no page waits behind a queue, and nothing has to be counted.

### PostgreSQL

`tell` is `postgres.notify`. The channel is the name of the program's `Live` and the news as JSON, or a digest if that is longer than 63 bytes. All pages of a server share one connection, which `pubsub` keeps beside the pool. Behind PgBouncer give the pool `listening(with:)`.

**Look at the primary.** A replica can be behind the news.

### SQLite and MySQL

A table `wisp_live` has one row for each thing that was told, with a number. `tell` adds one to it. Each server asks ten times a second for the numbers of what its pages follow, in one statement however many pages there are, and only while somebody follows.

A number for each and not a log of all news, since a log would have the fault with ids from above. The price is that two transactions which tell of the same thing wait for each other, so tell last. Several in one call are written in a fixed order, so that they cannot block each other.

`tell` with a `Live` that polls works on PostgreSQL too, but costs more there.

### What it costs

Sixteen tasks, each with one small insert in a transaction, all telling of the same thing. PostgreSQL 17 in a container, two runs of 3 seconds each:

| | Transactions a second |
| --- | --- |
| Without telling | 3,966 and 4,449 |
| `NOTIFY` | 1,799 and 1,680 |
| A row with a number | 963 and 758 |

**`NOTIFY` more than halves what one database can commit at most**, since PostgreSQL lets such transactions commit one after another. The lock is one for the whole server, so different things do not help. Recall.ai had outages from it with tens of thousands of writers. If you save thousands of rows a second, do not tell of each. PostgreSQL 19 wakes only those who listen, but by the account of DBOS it keeps the lock.

| Asking once | 1 thing followed | 100 | 1,000 |
| --- | --- | --- | --- |
| SQLite, in memory | 0.01 ms | 0.06 ms | 0.5 ms |
| MySQL 8.4 | 1.8 ms | 2.7 ms | 3.4 ms |

Ten times a second, that keeps SQLite busy for at most 0.5% of the time and one connection to MySQL for 2 to 3%.

**Pages that all look at once are no problem of their own.** 1,000 pages on one thing each read fifty rows, over ten connections, and all were done after 93 ms (median of 11, the worst 149). So sharing one read between pages is left out. It would also be a trap, since not everybody may see the same.

## Drawbacks

- **Somebody forgets to tell**, and nothing notices. The page is then old until the next look.
- **A whole list for one new line.** Fine for fifty rows, wrong for a page of a megabyte.
- **Each open page holds a connection and a place in the server.** Browsers open six connections to a site over HTTP/1.1, for all tabs together, so a proxy with HTTP/2 is needed soon. RFC 0011 says more.
- When the connection for listening breaks, every page looks again.
- One more crate, for which no app here has asked.

## Rationale and alternatives

- **Do nothing and show how it is done with `pubsub`.** The guide of Finch shows [such a page](../../../../finch-lang/guide/src/stdlib/listening.md). It is right for PostgreSQL, apart from the guard and the needless reads. This is the serious alternative, see question 1.
- **Send the content.** Faster, and what most do. But then each message needs the check who may see it, 8,000 bytes are the limit on PostgreSQL, and after a gap the page must read anyway. So the reading has to be written and tested in both cases, and would run only on bad days.
- **Keep the messages for a while**, as Solid Cable, AnyCable and Socket.IO do. It moves the gap from seconds to minutes. The rule for what comes after it stays.
- **A number for each line of a room**, given out at commit. Then "after 41" would be right. It is the third row of the first table, and halves the speed again. A program can add it where a list is too long to be read again.
- **Let a trigger of the database tell.** Nobody can forget it, and changes by hand count too. But it tells for every row of a mass update, looks different on each database, and knows tables, not meanings. A program can write one, as it is one `pg_notify`.
- **Let `wisp_orm` tell after each save**, as Rails can. `wisp_orm` has no hidden work on purpose.
- **Redis.** `pubsub` can hear it, but Redis does not belong to the transaction. A change could be told and not saved, or saved and not told.

## Prior art

| | What it does | What it teaches |
| --- | --- | --- |
| **[Turbo](https://turbo.hotwired.dev/handbook/page_refreshes)** for Rails | Sends "a single general signal", and pages load themselves again | The same idea, for whole pages |
| **[Action Cable](https://guides.rubyonrails.org/action_cable_overview.html)** | Who is not connected never gets a broadcast: "purely an online queue" | Without a look at the table there are gaps |
| **[Solid Cable](https://github.com/rails/solid_cable)** | A table, asked every 0.1 seconds. Tested on MySQL, SQLite and PostgreSQL | Asking is good enough, also for a large framework. We take the same pace |
| **[Phoenix Channels](https://phoenix.hexdocs.pm/channels.html)** | At most once. Advises a `last_seen_id` for what was missed | The advice has the fault with ids, unless commits come in order |
| **[Laravel](https://laravel.com/docs/12.x/broadcasting)** | Warns that a broadcast can overtake its transaction, and has `ShouldDispatchAfterCommit` | Being right must not need an option |
| **[Socket.IO](https://socket.io/docs/v4/connection-state-recovery/)** | Brings back missed messages, but it "will not always be successful" | The program must be able to start again anyway |
| **[DBOS](https://dbos.dev/blog/postgres-listen-notify-scalability)** | Collects news and sends it in batches. Also asks now and then | The way out if `NOTIFY` is too slow. Not built here |
| **[Recall.ai](https://recall.ai/blog/postgres-listen-notify-does-not-scale)** | Left `NOTIFY` after three outages | Say plainly what it costs |

## Verification

- Two servers with pages, and connections that are cut all the time. Each thing changes only once. Every page ends with the last state.
- The same with `polling` on SQLite and MySQL, with two processes.
- A rollback tells nobody. A slow page looks once for many changes.
- Somebody who is signed out gets `over`, and nothing after it.
- A browser that comes back and has missed nothing gets nothing.
- With real browsers: the starter on two servers with one PostgreSQL, one of which is stopped.

## Plan

1. `Live` with `hearing`, `tell` and `follow`, and the test with cuts.
2. `polling` and its table.
3. `page` and `following`. The starter follows its own list.
4. A note at the example under "Events" in RFC 0011, that ids do not tell what is new. **This is worth doing even if the rest is not accepted.**

## Unresolved questions

1. **Build it, or only write down how it is done?** Recommended: build it, but no more than is here. Rails, Laravel, Phoenix and Django (with a package) have something for it, and the mistakes in the first table are easy to make. Against it: no app here needs it, and for PostgreSQL alone a page of documentation would nearly do.
2. **SQLite and MySQL from the start?** Recommended: yes. Otherwise the starter cannot use it, and a program would have to change when it changes its database.
3. **Should it carry small things that nobody saves**, such as "Ada is typing"? Recommended: no. Then there would be two kinds of news with two promises, and the weaker one is easier to use.

## What was checked

- **Run, with a prototype of about 40 lines on `pubsub`:** two servers in one process with 400 pages on 200 things, each of which changed once, while listening connections were killed every 60 ms. Three runs, with 25 to 37 connections killed: **all 400 pages saw their change each time.** As a counter-test the same without looking again after a gap: 22 to 29 of 400 did.
- **Run:** the lost rows with ids, the crowd of 1,000 pages, and the costs in both tables. On an M5 Max with much other work (load 25 to 100) and databases in containers, so read them as proportions.
- **Read, not run:** the code of `pubsub`, and the other systems in their documentation, through a tool that sums pages up. DBOS and Recall.ai disagree about PostgreSQL 19, and I tried neither.
- **Not tried:** `polling` as a whole (only what one question costs), `page`, `following`, several processes or machines, PgBouncer, replicas, real browsers, SQLite in a file.

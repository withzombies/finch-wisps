# wisps

A web framework for the Finch language, and a shared word processor made with it.

```finch,ignore
import html
import wisp
import wisp.observe

let routes = wisp.Routes.new()
    .get("/birds/{id}") { req in
        let bird = (Bird.find(db, req.segment("id")?).orAbort()?).orNotFound("bird")?
        return wisp.html(html.page(title: bird.name, body: html.h1(bird.name)).render())
    }
let kernel = wisp.Kernel.new(routes)?
kernel.use(observe.AccessLog.new()).run(on: "127.0.0.1:8080")
```

To start a project of your own, install Finch, then:

```sh
finch run -p wisp_cli --bin wisp -- new ../birds
```

| Package | What it does |
| --- | --- |
| [`wisp`](crates/wisp/README.md) | Requests, routes, middleware, sign-in, sessions, WebSockets, metrics |
| [`html`](crates/html/README.md) | Pages as typed values |
| [`wisp_orm`](crates/wisp_orm/README.md) | Structs as rows, queries, relations, migrations |
| [`wisp_files`](crates/wisp_files/README.md) | Files that people send, in a folder or in S3 |
| [`wisp_testing`](crates/wisp_testing/README.md) | A browser for tests, without a network |
| [`wisp_metrics`](crates/wisp_metrics/README.md) | Counters, times and the page for Prometheus |
| [`wisp_queue`](crates/wisp_queue/README.md) | Jobs that are done later and tried again |
| [`wisp_once`](crates/wisp_once/README.md) | Work that is done once, however often it is asked for |
| [`wisp_cli`](crates/wisp_cli/README.md) | Commands for a program, and new projects |
| `wisp_mail` | Writing and sending mail |
| `wisp_crdt` | Text that several people edit at once |
| [`wisp_cluster`](crates/wisp_cluster/README.md) | Links between servers that exchange what each lacks |

`wisp_orm`, `wisp_mail`, `wisp_crdt`, `wisp_cluster`, `wisp_metrics` and `html` can be used without `wisp`.

`apps/folio` is the word processor: accounts, sharing, comments, suggested edits, tables, pictures and history, on one server or several. [`CLAUDE.md`](CLAUDE.md) says how to run it and how it works.

## Checking a change

From the workspace root, run the whole suite or check one rule more closely, for example how the queue finds the next time a job is due.

```sh
finch test --workspace --coverage --lcov target/coverage.info
finch test -p wisp_queue anElapsedScheduleBracketsTheClock --seed 7 --tries 30000
finch fuzz -p wisp_queue --lib anElapsedScheduleBracketsTheClock --for 1m
finch mutate crates/wisp_queue/src/timetable.finch
```

`finch fuzz` saves a small failing example in the package's `tests/failures/`. Keep it with the fix and `finch test` will replay it. `finch mutate` reports changes the tests missed. Some changes give the same answer for every input.

For a run with no skips, set up [PostgreSQL and MySQL](crates/wisp_orm/tests/databases.finch) and [S3](crates/wisp_files/src/s3_tests.finch), then add `--deny-skips` to the workspace test command.

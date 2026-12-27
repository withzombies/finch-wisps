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

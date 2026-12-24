# RFC 0016: Numbers of your own, and one request followed through

**Status:** Accepted on 24 December 2026 and implemented on the same day, except step 5. *What was built* at the end says what came out otherwise. *Today* means Wisps `90d5b11` with the Finch installed on 24 December 2026. Examples marked `ignore` do not compile with today's packages. Most of them compiled and ran against a prototype, and *What was checked* says which.

## Summary

The two parts can be accepted alone.

**A.** `observe.Metrics` shows three fixed numbers, and nobody can add one. A small new crate, `wisp_metrics`, has counters, times and gauges as plain values. A package hands out its numbers as a list, and the program puts the lists on one page. A label takes its values from a list that is fixed when the counter is made, so it cannot grow.

**B.** Only the access log knows which request it speaks of. The program makes one task-local key and gives it to the kernel, its logger, its queue and its HTTP client. Then each of them carries the same W3C trace id:

```finch,ignore
let current = tasks.Scoped<trace.SpanContext?>(default: nil)
let logger = log.jsonLogger(target: "app").withTrace(current)
let queue = wisp_queue.JobQueue<Work>.new("mail").tracing(current)
let kernel = (wisp.Kernel.new(routes)?).tracing(current)
```

Spans and OpenTelemetry collectors come later, and in Finch's library. `wisp` never sends anything.

## Motivation

**Numbers cannot be joined.** `wisp_cluster` writes the Prometheus format [by hand](../../wisp_cluster/src/peers.finch#L79). It forgets line breaks in a label, which [`labelValue`](../src/observe/metrics.finch#L163) handles. A label with one breaks its line in two, and the page is malformed. Folio [serves that page](../../../apps/folio/src/serving.finch#L104), without its requests, since two pages cannot be one. Roost counts lost packets and [can only log them](../../../apps/roost/src/main.finch#L54). The numbers of a queue reach no page.

**Counting is slow when many do it.** `Metrics` keeps everything in [one actor](../src/observe/metrics.finch#L35), so all requests wait for each other. Time for one request through a kernel with one route, in microseconds:

| | 1 task | 8 tasks |
| --- | --- | --- |
| No middleware | 2.7 | 18 |
| `Metrics` today | 4.5 | 59 |
| The same times in atomics, in places made beforehand | 3.1 | 21 |

(Apple M5 Max, release build, best of 7 rounds of 20,000 requests for each task. Other builds were running. Three runs gave 59 to 86 for the 59.)

**The id is on one line of many.** [`AccessLog`](../src/observe/access_log.finch#L57) writes `request_id`. The loggers for mail, the cluster and jobs do not, and a handler has to add it by hand. A slow statement is not reported at all.

**The library is nearly there.** `Logger.withContext` reads a [task-local key](../../../../finch-lang/stdlib/tasks/tasks.finch#L40), and nobody here uses it. We tried where such a key arrives: in tasks of a scope, `par let`, `parMap`, below `withTimeout`, and in the method of an actor. It arrives in all of them.

## Guide-level explanation

### A: Count something

```finch,ignore
let lost = wisp_metrics.Counter.new("roost_lost_packets_total", "Packets the system threw away.")
let sending = wisp_metrics.Timing.new("mail_send_seconds", "Time to hand over a letter.", upToMs: [50, 250, 1000, 5000])
lost.add(3)
sending.took(micros: micros)

wisp_metrics.gauge("open_connections", "Connections to the database.") { .some(Float64(pool.openedCount())) }
```

Pass the first two to whoever counts, like a database handle. Copies count together. A gauge is for what has a size already, and is asked when the page is. `nil` leaves the number out. There is no gauge to set, because such a copy is wrong as soon as somebody forgets it.

### A: Labels

A label is a type that knows its name, and the counter is given every value it may have:

```finch,ignore
enum Outcome: Hashable, Equatable { case sent; case refused }

impl wisp_metrics.Label for Outcome {
    static func names() -> [String] { ["outcome"] }
    func values() -> [String] { [match self { case .sent => "sent" case .refused => "refused" }] }
}

let letters = wisp_metrics.CounterBy<Outcome>.new("letters_total", "Letters handed over.", of: [.sent, .refused])
letters.add(.sent)
```

Each value is on the page from the start, with 0. If `.refused` is left out of the list, it is counted as `outcome="other"`. So nobody can fill the memory by inventing values. **Never label by path, id, address of a visitor or text of an error.** With a list you cannot do it by accident, since you would have to know them all.

### A: The page

```finch,ignore
let requests = observe.Metrics.over(routes)
let page = wisp_metrics.Page.new([lost.family(), letters.family()]
    .appending(contentsOf: requests.families())
    .appending(contentsOf: cluster.families(prefix: "folio"))
    .appending(contentsOf: queue.families(db, prefix: "mail")))?
let nodeRoutes = wisp.Routes.new().get("/metrics") { _ in observe.reply(page) }
```

A name that comes twice or is malformed is an error here, when the program starts. In folio and roost the lines for the page become one call. The page describes your traffic, so keep it off the public address.

### B: One id everywhere

With the four lines of the summary, a request writes this. These lines are from the prototype, with the ids cut and without `request_id`, which the access log then no longer needs:

```text
INFO [birds] in a task of it trace_id=4bf92f35…
WARN [sql] slow statement text="WITH RECURSIVE n(i) AS …" ms=248 trace_id=4bf92f35…
INFO [birds] called by the other trace_id=4bf92f35…
INFO [http] request method=GET path=/start status=200 duration_ms=249.185 trace_id=4bf92f35…
INFO [jobs] job done trace_id=4bf92f35…
```

"The other" is a second request, sent with Finch's HTTP client. The job ran after the request had ended. Make one logger for the program and derive the others with `withTarget`. They keep the key, so no call has to remember it.

**There is one id, not two.** `req.id`, the `requestId` in an error and the header `X-Request-Id` of the reply are all the trace id. Behind your own proxy, write `kernel.tracing(current, acceptingIncoming: true)`. Then a `traceparent` is continued. Without one, an `X-Request-Id` that is a UUID or 32 hexadecimal digits becomes the trace id. Without `acceptingIncoming` a stranger cannot choose what your log says.

Other servers get the id, and slow statements show it:

```finch,ignore
let client = http.defaultClient().withTrace(current)      // sends traceparent

let db = wisp_orm.Timed<sqlite.SqlitePool>.over(pool) { sent in
    statements.took(micros: sent.micros)
    if sent.micros > 200_000 { slow.warn("slow statement", attrs: [log.Attr.str("text", sent.text), log.Attr.int("ms", sent.micros / 1000)]) }
}
```

`Timed` tells of every statement, and the program decides what is slow. The closure runs in the task that asked, so its line has the id. `sent` has the text without the values. What somebody wrote into the text by hand stays in it, so use parameters.

## Reference-level explanation

### A

```finch,ignore
pub trait Label: Hashable & Send { static func names() -> [String]; func values() -> [String] }
pub struct Family { name, help, kind, read: (() -> [Sample]) & Send }      // private fields
pub func gauge(_ name: String, _ help: String, _ read: (() -> Float64?) & Send) -> Family
pub func gauges<L: Label>(_ name: String, _ help: String, _ read: (() -> [(L, Float64)]) & Send) -> Family
pub enum MetricError { case name(String); case twice(String) }
impl Page { static func new(_ families: [Family]) -> Result<Page, MetricError>; func render() -> String }
```

- **`Family` is the only thing a package has to know.** `wisp`, `wisp_cluster` and `wisp_queue` depend on `wisp_metrics`, which depends on nothing. They do not depend on each other. A library such as `sqlite` need not know it: its pool has `openedCount()`, and the program writes the gauge.
- **Units.** The page has seconds, as [Prometheus asks](https://prometheus.io/docs/instrumenting/writing_clientlibs/). `Timing` takes microseconds, which is what `Instant` gives. A counter's name must end in `_total`. The full name stands in the source, so that it can be searched for. For a moment, show the Unix time and [not the time since](https://prometheus.io/docs/practices/instrumentation/). Two queues in a program would give the same names, so `families` asks for a prefix.
- **Memory** is fixed when a counter is made. `gauges` reads its labels anew each time, so it keeps nothing, but its closure must bound them itself. For the cluster these are the configured peers.
- **Counting never waits for a lock.** Each place is an `Atomic`, found in a dictionary that does not change. With 8 tasks counting as fast as they can, one call took 0.3 to 0.6 µs for `Counter`, and 1.5 to 1.7 for `CounterBy` and `Timing`. An actor with a dictionary took 33 and a `Mutex` 1.5. All 8,000,000 calls were counted.
- **Reading is not one moment.** The sum of a `Timing` can lack a call that its count has. Its count is made from its buckets, so those agree.
- **A gauge has 2 seconds**, like a check of [`Health`](../src/observe/health.finch#L33). All are read at the same time, and a late one is left out. Prometheus gives up the whole page [after 10](https://prometheus.io/docs/prometheus/latest/configuration/configuration/), and one slow database should not hide the rest.
- **Escaping happens in one place.** Labels escape backslash, quote and line feed, and help texts [only the first and the last](https://prometheus.io/docs/instrumenting/exposition_formats/). `text/plain; version=0.0.4` is the only format.

**`observe.Metrics` has to know the routes beforehand**, or it needs a lock again. The same atomics in a `ConcurrentMap` took 46 µs instead of 21. So it is made from `Routes`. A method is an enum in Finch and a status becomes `2xx`, so all places are known. A route that was added later counts as `other`.

### B

- **The key is `tasks.Scoped<trace.SpanContext?>`.** Both types are in the library, so packages agree on it without knowing each other. It is a value that the program makes. Nothing is global, and two kernels in a test do not mix.
- **The kernel binds it, not a middleware.** A socket's conversation begins after all middleware has returned. In our test a key bound by a middleware was gone there, and one bound by the kernel was not. So `observe.RequestId` goes away, and with it the rule that it must be outermost.
- **A new trace** gets random numbers from the system. An incoming one is passed on unchanged, since `wisp` records no span that could be the parent. `sampled` is set in a new trace, because other services usually record nothing without it. A malformed `traceparent` starts a new trace.
- **`tracestate` is dropped.** [W3C says it must be sent on](https://www.w3.org/TR/trace-context/), and `SpanContext` has no place for it. This belongs in the library, with step 1.
- **The client** adds `traceparent` if a trace is current. That tells the other side an id of yours, so it is asked for with each client and is never the default.
- **A job** keeps `traceparent` in a new column of `wisp_jobs`, 55 characters or null. The key is bound around the attempt and around `JobLog`. Each attempt has the same id. A job from the timetable has none, and gets a new one. If `once` finds an older job, that one keeps its own. Only the trace is kept, and never other attributes, since those could be private and the table is read by operators.
- **Between nodes there is nothing to carry.** `wisp_cluster` sends what others lack, in batches, later and again. An id in each entry would be saved for ever and say little. The cluster should take the program's logger instead of [making its own](../../wisp_cluster/src/cluster.finch#L182).
- **A task that began before the request has no id**, such as the writer behind an `Outbox`. That is right, since it works for many.
- **`Timed`** passes everything on like [`Meter`](../../wisp_orm/src/meter.finch). Asked directly, a pool's time includes waiting for a connection. In a transaction it does not. For `withRows` the time runs until the block ends, since the connection is taken that long.

**What it costs**, with the same setup as above, in microseconds for a request:

| | 1 task | 8 tasks |
| --- | --- | --- |
| No middleware | 2.7 | 18 |
| `RequestId` today | 5.7 | 20 |
| `Kernel.tracing` | 4.6 | 22 |
| One span with the library, made into JSON | 7.0 | 25 |
| 21 spans | 55 | 133 |

So an id and one span are cheap, and a span for each middleware, view or row is not. For each request we do **not** make spans of layers, copy headers or bodies, note where in the source a statement stands, or put the id into the SQL.

### B: Spans, later

`trace` in the library has spans, parents, sampling and `traceparent`. Before a server can use it for each request, the library has to change:

| Today | Needed |
| --- | --- |
| A tracer's key is private | `makeTracer(…, current: key)`, so that logs, jobs and spans agree |
| A span's name is fixed when it begins, and the route is known only afterwards | `span.setName` |
| `startMicros` counts from the start of the process | The time of day, which a collector requires |
| `JsonLinesExporter` keeps every line for ever, also after printing it | An exporter that keeps nothing |
| A stranger's `sampled` flag beats the sampler | The choice to ignore it |

With a sampler of 0.0 and a stranger's `traceparent` ending in `-01`, today's tracer kept 1 span of 1. W3C [warns of this](https://www.w3.org/TR/trace-context/): an attacker could overwhelm an application with tracing.

**Sending to a collector is for later, and for the library.** [OTLP takes JSON over HTTP](https://opentelemetry.io/docs/specs/otlp/), so it needs no protobuf. The work is in the bounded queue, the batches and the retries. After that, `wisp` adds one middleware with one span for each request, and nothing else. Until then a log in JSON with `trace_id` answers most questions.

### Where the code goes

| | |
| --- | --- |
| **Standard library** | `Logger.withTrace`, `Client.withTrace`, `tracestate`, later the table above and OTLP. Any program wants them, W3C sets the behaviour. The prototype did the first two outside it, in about ten lines each |
| `wisp_metrics`, new | All of part A. Any server wants it and the format is a standard, but the interface is taste and needs nothing private. It may move to the library once it has proved itself |
| `wisp` | `Kernel.tracing`, `observe.Metrics.over`, `observe.reply` |
| `wisp_queue`, `wisp_cluster`, `wisp_orm` | `families` for the first two, `JobQueue.tracing`, `Timed` |
| The application | Which numbers, what is slow, alarms, dashboards, who may see the page |

This replaces `Metrics.reading` and `observe.Reading` in [RFC 0001 of `wisp_queue`](../../wisp_queue/rfcs/0001-jobs-that-hang.md). `jobs_behind_seconds` becomes one of the queue's families.

## Drawbacks

- A counter that nobody puts on the page counts in silence. A registry would prevent that, but it has to be passed around or be global.
- `429` and `404` are both `4xx` on the page. The access log has the exact status.
- `X-Request-Id` in other forms, such as `abc-1`, is no longer kept, and a UUID loses its dashes.
- A queue made without `tracing(current)` loses the id, and nothing says so.

## Rationale and alternatives

- **Do nothing.** Every package goes on writing the format, and jobs stay without an id.
- **A closure that returns numbers**, as `Metrics.reading`. It is enough for gauges. For counters everybody needs atomics, and nothing checks names or labels.
- **Labels as strings with a most number of series.** It needs a lock, and whoever comes first gets the places. An attacker comes first.
- **`Scoped<[log.Attr]>` as the shared key**, which `withContext` takes today. Then the queue and the client would have to look for an id among attributes, or save them all.
- **A logger in the request.** Jobs and the database do not have the request.
- **A request id beside the trace id.** Then there are two to search for.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Prometheus clients** | A [global registry is required](https://prometheus.io/docs/instrumenting/writing_clientlibs/) of each. Go's `promauto` [may be ignored](https://pkg.go.dev/github.com/prometheus/client_golang/prometheus/promauto) by those who dislike global state *(search result)*. Labels should have [fewer than 10 values](https://prometheus.io/docs/practices/instrumentation/), and known series should start at 0 | We leave out the registry. A fixed list gives the zeros for nothing |
| **OpenTelemetry in Python** | The method was a label, so random methods [could fill the memory](https://github.com/advisories/GHSA-5rv5-6h4r-h22v) | The bound must be in the counter, not in advice |
| **Micrometer** | A gauge [holds its object weakly](https://docs.micrometer.io/micrometer/reference/concepts/gauges.html), and shows NaN once that is collected | Our closure keeps what it reads |
| **Spring's Observation** | One call gives numbers and spans, with [keys of few and of many values](https://docs.spring.io/spring-boot/reference/actuator/observability.html). For `@Async` and Reactor, carrying the context must be switched on | The two kinds of keys are easily mixed up, so we keep numbers and traces apart. Child tasks inherit here |
| **OpenTelemetry in Go** | One test found [35% more CPU](https://coroot.com/blog/opentelemetry-for-go-measuring-the-overhead/) at 10,000 requests a second. Its author sells another method | Do not trace by default |
| **OpenTelemetry in Rails** | One team got [thousands of spans for a request](https://deploy.equinix.com/blog/leveraging-opentelemetry-tracing-to-tune-our-rails-monolith) from Active Record *(search result)* | No span for each statement |
| **Laravel** | [`Context`](https://laravel.com/docs/13.x/context) is on each log line and travels with jobs. [`DB::listen`](https://laravel.com/docs/13.x/database) tells of each statement | The model for part B. We carry only the id |
| **Rails** | [`logger.tagged`](https://guides.rubyonrails.org/debugging_rails_applications.html). Tags in SQL switch prepared statements off | We keep the id out of the SQL |
| **Phoenix** | [`telemetry`](https://telemetry.hexdocs.pm/telemetry.html) calls handlers at once, and removes one that fails | A number that stops in silence is worse than none |
| **Ktor** | [`CallId`](https://ktor.io/docs/server-call-id.html) and `callIdMdc`. By default an id with capital letters is refused | One form of id avoids the question |
| **Go** | [`slog`](https://pkg.go.dev/log/slog) finds the trace only if each call passes its context. [`expvar`](https://pkg.go.dev/expvar) adds `/debug/vars` and the command line by being imported | A task-local key cannot be forgotten in a call. Nothing appears by an import |
| **Rust's `tracing`** | [`Span::enter` across an `await`](https://docs.rs/tracing/latest/tracing/) gives wrong traces | Blocks such as `withValue` cannot do that |
| **Swift Metrics** | [`MetricsSystem.bootstrap`](https://github.com/apple/swift-metrics), once for the whole process | Libraries should not choose where numbers go. A list of `Family` does it without a global |

We looked for complaints about the weight of OpenTelemetry in Django and Laravel, and found nothing we could check.

## Verification

- Eight tasks count, and the page has every call and no series that was not planned.
- Random text in labels and help is read back by a parser of the format, and `promtool check metrics` accepts the page.
- A request with `Metrics` and 8 tasks takes at most twice as long as without. Otherwise the design of part A is wrong.
- One id in a handler, its tasks, a job, a second server and a socket, also with many requests at once. No id after the request. A stranger's `traceparent` changes nothing without `acceptingIncoming`.

## Plan

Each step can land alone.

1. **B.** *Library:* `Logger.withTrace`, `Client.withTrace`, `tracestate`. `wisp`: `Kernel.tracing` instead of `RequestId`, and the starter. This is the smallest useful step.
2. **B.** `JobQueue.tracing`, with a migration, and `wisp_orm.Timed`.
3. **A.** `wisp_metrics`, `observe.Metrics.over` and `observe.reply`.
4. **A.** `families` of the queue and the cluster. The cluster's own writer goes, and it takes a logger.
5. **B.** *Library:* the table of what spans need, then one middleware in `wisp`. OTLP when somebody has a collector to try it with.

## Unresolved questions

1. **Is the trace id the only id?** Recommended: yes.
2. **Are ids from outside refused unless asked for?** Recommended: yes. Today they are kept.
3. **Does the format start in a crate, not in the library?** Recommended: yes. Moving it later breaks only imports.
4. **Does `Metrics` show `2xx` and not each status?** Recommended: yes. It keeps the page small and the places known.
5. **Does OTLP wait, and never come to `wisp`?** Recommended: yes.

## Future possibilities

`static let` on types would give a label its name as a constant, and lists as defaults would give `Timing` its usual bounds. Memory and tasks of the process can follow once Finch tells them, and times by label or sizes in bytes when a program needs them.

## What was checked

- **Run, today's code:** the broken label, where a task-local key arrives, the key lost in a socket, the sampler, the 1,000 lines that `JsonLinesExporter` kept, and the missing `setName`. The tables, on a busy machine.
- **Run, a prototype of A** as a crate: everything in the reference section except as listed below, 8 tasks with exact sums, `other`, the three escapes, a gauge too late, a name twice, a name without `_total`. The faster `Metrics` was only a middleware with one route and no statuses.
- **Run, a prototype of B** in copies of `wisp` and `wisp_queue`: a real server on a free port, a handler, its task, a slow statement, a request to itself with Finch's client, a socket, and a job done later. All had the right id. The 381 tests of `wisp` passed with `RequestId` still there. `withTrace` was a sink and a transport of our own.
- **Read:** the linked pages, most through a tool that summarises them.
- **Not tried:** `families` of the queue and the cluster, `Metrics.over`, `observe.reply`, a real Prometheus or collector, an id for jobs of the timetable, a malformed `traceparent`, the migration of `wisp_jobs`, PostgreSQL, HTTP/2, streamed replies, Linux.

## What was built

Steps 1 to 4, and all five questions as recommended. Otherwise than above:

- **The loggers and the client are in `wisp.observe` for now**, as `tracedLogger(logger, by: current)` and `tracedClient(client, by: current)`. `Logger.withTrace` and `Client.withTrace` are asked for in Finch and will replace them. Until then a stored `log.TextLogger` changes its type with the key, so `ConsoleMailLog` does not have it yet.
- **`AccessLog` writes `trace_id` itself**, so it has the id with any logger, and a logger with the key does not add it twice.
- **An answer in pieces has the key as well**, while its pieces are made. So has a refusal of the server's own, such as 431.
- **A job without a request gets its id when it is queued**, so all attempts share one.
- **`JobLines` replaces `ConsoleJobLog`** and takes any logger. Folio's own version of it is gone.
- **`wisp_queue.migrations()` replaces `migration()`**, since there are two now.
- **`TimingBy` has labels**, because `observe.Metrics` needs it. `Timing` has the usual bounds without being told.
- **`Metrics` counts HEAD as GET**, and what no route answers as method `any`, route `unmatched`.
- **The queue shows** `<prefix>_jobs` by state and `<prefix>_jobs_behind_seconds`.
- **The cluster takes a closure**, `Settings.tell`, and not a logger, whose type would have to be a parameter of `Cluster`.
- **Roost has no page**, since it has no address that the public does not reach.

Measured with 101 routes, in microseconds for a request (release build, other programs running): without middleware 3.9 with one task and 21 with 8, with `Metrics` 5.8 and 31, with `tracing` 6.8 and 31. The page has 141 KB and takes 4 ms. `promtool check metrics` accepts the page of a running Folio, and a letter's line there had the id of the request that asked for it.

Not tried: a real Prometheus over time, a collector, HTTP/2.

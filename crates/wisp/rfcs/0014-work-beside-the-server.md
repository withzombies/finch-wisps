# RFC 0014: Work beside the server, and how it all stops

**Status:** Accepted on 24 December 2026 and **implemented**, see [What was built](#what-was-built). *Today* means `90d5b11` with the Finch installed on 24 December 2026. The examples marked `finch,ignore` need the proposed API. The core of it was built and run as a prototype, see [What was checked](#what-was-checked).

## Summary

Most servers do more than answer requests. They send letters, sweep old sessions and keep links to other servers. `wisp` has no place for that, so each program starts and stops it by hand. This proposes a value that holds a kernel and the work beside it:

```finch,ignore
wisp.Program.new(kernel)
    .beside("letters", onFailure: .stopTheProgram) { stop in
        queue.run(db, crew, shift, until: stop)
        return .ok(())
    }
    .run(on: "127.0.0.1:8080")
```

It stops in one fixed order: not ready any more, no new connections, requests and sockets finish, then the work, then whatever the program opened. Each step has a limit and is logged. If work fails, the caller has said what happens. A second signal stops the waiting. Nothing is global, and a test runs it all with a `Cancellation` instead of a signal.

## Motivation

**Work has no place, so everybody builds one.** `Kernel.serve` handles the signals and gives nobody else the `Cancellation` ([kernel.finch:100](../src/kernel.finch#L100)). Two programs show what follows:

- `roost` starts three tasks and tells two of them to stop with a counter, which they look at each second. An hour is 3,600 sleeps ([main.finch:71](../../../apps/roost/src/main.finch#L71)). The result of `sweep` is thrown away. If it fails every hour, nobody hears of it.
- `folio` repeats the body of `Kernel.serve`, signals and error texts included, to stop its links to other servers after its editors ([serving.finch:71](../../../apps/folio/src/serving.finch#L71)). Its letters need another scope and another `Cancellation` around that ([main.finch:73](../../../apps/folio/src/main.finch#L73)).

**`/readyz` can never say that the server is stopping.** The listener closes first. A program with `Health` and a slow request, told to stop while that runs, prints:

```text
/readyz while serving: 200
/readyz while stopping: http transport error: ConnectionRefused
the request in progress: 200
```

A load balancer that asks every few seconds goes on sending visitors to a closed port until its next question.

**A second signal does nothing.** `process.withSignalCancel` listens until its block returns, and only the first signal counts. A program that took two seconds to stop got three `SIGTERM` and ended after two seconds all the same. Whoever presses Control-C again has to find `kill -9`.

## Guide-level explanation

### Before, beside and after

```finch,ignore
func main() -> Result<Void, String> {
    let db = open()?                    // before: ordinary lines
    _ = migrator.run(db)?
    let ended = wisp.Program.new(kernel(db)?)
        .beside("old sessions", onFailure: .startAgain(afterMs: 60_000)) { stop in
            while true {
                _ = sessions.sweep().mapError { e in f"{e}" }?
                if wisp.rest(3_600_000, unless: stop) { return .ok(()) }
            }
        }
        .run(on: "127.0.0.1:8080")
    db.close()                          // after: ordinary lines, if needed at all
    return ended.mapError { e in f"{e}" }
}
```

- **Before** needs no hook. Open the database and run migrations in the lines above. If one fails, `?` ends the program and no port was ever open. A signal during them ends the program at once, as today.
- **Beside** starts once the port is bound, so work never runs in a program that could not start.
- **After** needs no hook either. `run` returns when every request and all work has ended, so nothing can still use what you close below it. Most handles close by themselves.

`wisp.rest` sleeps, or returns `true` at once when `stop` is cancelled. So an hour is one sleep, and stopping takes no time.

### When work fails

`onFailure` has no default. Each piece of work says it, where it is named. Finch will soon allow enums as defaults, and this stays without one on purpose:

| | What happens | For example |
| --- | --- | --- |
| `.stopTheProgram` | Everything stops in the usual order, and `run` answers `.err(.work("letters", why))` | Without it the program is of no use, and systemd or Kubernetes starts it anew |
| `.startAgain(afterMs:)` | It is logged, and the work starts again after the pause | A feed whose other end goes away at times |
| `.goOnWithout` | It is logged once | Something nice to have |

Work given to `beside` is meant to last. **If it returns before it was told to stop, it has failed, also with `.ok`.** A loop that ended by mistake is otherwise noticed weeks later. For work that is done once there is `once("fetch the rates", onFailure: .startAgain(afterMs: 5_000)) { stop in rates.fetch() }`.

If requests need its result, do it before `run`, or let `Health` check for it. A trap is not a failure in this sense. It ends the whole process, as everywhere in Finch, and nothing here can catch it.

### Behind a load balancer

With `.pausing(ms: 10_000)`, a server that is told to stop first goes on as before for ten seconds, and only `/readyz` answers 503. So the balancer looks elsewhere while its last visitors are still served. Choose more than its interval times the failures it waits for. The default is no pause, since otherwise every restart during development waits.

On Kubernetes the answer of `/readyz` is not what helps. A pod that ends [counts as not ready in any case](https://kubernetes.io/docs/concepts/workloads/pods/pod-termination/). But it is told to stop *at the same time* as the balancers are told to forget it, so the pause is needed all the same. A `preStop` hook that sleeps does the same. Use one of the two, not both.

### A private address

`.also(nodeKernel, on: nodes)` serves a second kernel, for metrics, health checks or other servers. It stops last, after the work. So `/readyz` and `/metrics` on it can be asked during the whole stop.

### Work that comes back

There is no `every(minutes:)`. There are two needs, and each has a way already:

- **Once for all servers, and not to be forgotten**, such as a weekly letter: `wisp_queue.Timetable`. It keeps its moments in the database, and `timetable.run(db, shift, until: stop)` is itself work for `beside`.
- **In each process, for itself**, such as counting lost packets: a loop with `rest`, as above. This also suits a chore that does no harm twice, in a program without a queue.

### In a test

A test binds port 0 and runs `par let ended = program.serve(server, until: stop)`. It talks to `server.localPort()`, calls `stop.cancel()` and reads `ended`. No signals, no fixed port and no sleeping. `telling { step in … }` hands each step to the test as a value.

## Reference-level explanation

### The API

```finch,ignore
pub enum AfterFailure { case stopTheProgram, case startAgain(afterMs: Int), case goOnWithout }

impl Program {
    pub static func new(_ kernel: Kernel) -> Program
    pub func beside(_ name: String, onFailure: AfterFailure, _ body: ((tasks.Cancellation) -> Result<Void, String>) & Send) -> Program
    pub func once(_ name: String, onFailure: AfterFailure, _ body: ((tasks.Cancellation) -> Result<Void, String>) & Send) -> Program
    pub func also(_ kernel: Kernel, on server: http.Server) -> Program
    pub func pausing(ms: Int) -> Program                      // 0
    pub func grace(ms: Int) -> Program                        // 15,000, for the work
    pub func telling(_ tell: ((Step) -> Void) & Send) -> Program   // the console

    pub func run(on address: String, maxInFlight: Int = 1024) -> Result<Void, ServeError>
    pub func serve(_ server: http.Server) -> Result<Void, ServeError>
    pub func serve(_ server: http.Server, until stop: tasks.Cancellation) -> Result<Void, ServeError>
}

impl Request { pub func isStopping() -> Bool }
pub func rest(_ ms: Int, unless stop: tasks.Cancellation) -> Bool
```

`run(on:)` and `serve(_:)` **move here from `Kernel`**, so there is one way to start a server. `ServeError` gets `work(String, String)`, the name and the reason. The reason is a `String`, as in `Health.checking`, since a program only prints it. Two pieces of work with one name, or a restart without a pause, are mistakes of the programmer and trap.

### The order

| | What happens | How long |
| --- | --- | --- |
| 1 | `/readyz` answers 503 on both addresses, and `req.isStopping()` is true | |
| 2 | Pause. New requests are still answered | `pausing`, 0 |
| 3 | The public listener closes. Requests go on, and sockets get close code 1001 | `graceMs` of `http.Server`, 5 s. The rest is cancelled |
| 4 | All work is told to stop, at the same moment | `grace`, 15 s. The rest is cancelled, and named in the log |
| 5 | The private listeners close | their own `graceMs`, 5 s |
| 6 | `run` returns, and the program closes what it opened | |

- **Work stops after the requests**, because a request may still hand it something, such as a letter.
- **All work stops together.** Two pieces that need an order are one piece, whose block says it with two `Cancellation`s.
- **15 seconds**, because a `Shift` of `wisp_queue` gives its jobs [10 by itself](../../wisp_queue/src/work.finch#L75) and then has to write down how they went. All limits add up to 25, and Kubernetes [kills after 30](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/). **With a pause of more than 5 seconds, raise `terminationGracePeriodSeconds`.** Docker waits 10 seconds *(from memory)*.
- **The same order for every reason**: a signal, a `Cancellation`, failed work, or a listener that broke. Only a broken listener skips the pause, since nobody can come any more.
- **Work that fails while stopping** is logged. With `.stopTheProgram`, `run` also answers with the error. It is never started again then.
- **The first failure is the one that `run` answers with.** All are logged when they happen.

**What cancelling means.** Finch cancels a task where it waits and in its loops. So work that ignores `stop` ends as well, even a loop that only calculates. The exception is a long call into a foreign library, which `run` has to wait for *(a guess, not tried)*. In that case only the kill of the system helps, and the log has the name.

**Signals.** The first `SIGINT` or `SIGTERM` begins the order. The second cancels the pause, the requests and the work at once. The steps still come in order, and the program still returns from `run`, so files and databases are closed properly. Further ones do nothing.

**How `Health` knows.** `Program` gives each kernel that it serves a `Cancellation`, and the kernel passes it on in each `Request`. `Health` reads `req.isStopping()` and answers 503 with a check named `stopping`. Nobody has to connect the two, so nobody can forget it. A handler that waits long, such as one for polling, can ask as well. In a test with `kernel.handle(request)` it is false.

### What is said

`Step` is an enum with a text for each case. By default it goes to `log.consoleLogger(target: "program")`, failures and late work as errors. From the prototype, with a queue whose job was in progress:

```text
INFO [program] listening on port 62222
job 1 begins
INFO [program] asked to stop, so not ready any more
INFO [program] no new connections
INFO [program] every request has ended
INFO [program] old sessions ended
INFO [program] timetable ended
job 1 is done
INFO [program] jobs ended
```

### What stays in the application, and what goes elsewhere

- **The application** opens and closes its resources, chooses pause and limits, and says what a failure means. Work that has something to hand over when it ends does that in its own block.
- **`wisp_cli`**: the block of `site` returns a `Program` instead of a `Kernel`, so `serve` can also do the jobs. `jobs:work` stays, for those who want a process of its own.
- **The standard library** should get `rest`, perhaps as `stop.wait(milliseconds:) -> Bool`. A command line program wants it too, and it has one right behaviour. It is written twice already, as `httpPause` in [`http`](../../../../finch-lang/stdlib/http/server.finch#L367) and as `rest` in [`wisp_queue`](../../wisp_queue/src/work.finch#L226). Until then `wisp.rest` is public. `Program` itself is about web servers and taste, and stays here.

### Folio afterwards

```finch,ignore
wisp.Program.new(kernel)
    .beside("letters", onFailure: .stopTheProgram) { stop in … }
    .beside("links", onFailure: .stopTheProgram) { stop in … }
    .also(nodeKernel, on: nodes)
    .serve(server)
```

No signals and no second copy of the error texts. Its pause of 200 ms, so that last edits reach another server, moves into the block for the links. The private listener stays open meanwhile. In `roost`, the scope and the counter go.

## Drawbacks

- One more word: `Program.new(kernel).run(on:)` instead of `kernel.run(on:)`, also for the smallest server.
- A failure that comes back every minute is logged every minute, for ever. Nothing gives up by itself.
- Work shares the process with the requests. A trap or too much memory in one ends both. Whoever fears that uses `jobs:work`.

## Rationale and alternatives

- **Do nothing.** `withScope`, `withSignalCancel` and `server.serve(kernel, until:)` are enough to build it, and `folio` did. But it left out the second signal and readiness, and `roost` built something else.
- **`kernel.beside(…)`, without a new type.** Shorter. But a kernel is also what a test calls with `handle` and what `also` takes, and in both cases its work would silently not run.
- **Phases with numbers**, as in Spring, or **reverse order of starting**, as in Erlang and Swift. Both can say more. We found no program here that needs it, and ordinary blocks can already say it.
- **Hooks for starting and stopping**, as in Ktor or Puma. The two halves of one thing then stand apart, and something has to be stored between them. A block that lasts as long as its work keeps both together.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Spring** | [Requests finish in the earliest phase of stopping](https://docs.spring.io/spring-boot/reference/web/graceful-shutdown.html), with a limit for each phase | A stated order. It was missing at first: [a connection pool closed before the last request was done](https://github.com/spring-projects/spring-boot/issues/20935), and [scheduled work was cut off](https://github.com/spring-projects/spring-boot/issues/30556). [The health pages cannot be reached while stopping](https://github.com/spring-projects/spring-boot/issues/24617), so the advice is [a sleep in `preStop`](https://docs.spring.io/spring-boot/how-to/deployment/cloud.html) |
| **Erlang/OTP** | [Children stop in reverse order, 5 s each, then are killed](https://www.erlang.org/doc/system/sup_princ.html). `permanent`, `transient` or `temporary` says who is started again | The caller decides, for each child. Restarting is safe there because processes share nothing. A trap here ends everything |
| **Phoenix** | [A drainer](https://phoenix.hexdocs.pm/Phoenix.Endpoint.html) sends sockets away in batches of 10,000, one each 2 s | All sockets that leave at once come back at once. See *Future possibilities* |
| **Ktor** | [Events such as `ApplicationStopped`](https://ktor.io/docs/server-events.html) | The page names three for stopping and does not say when each fires. An order that is not written down does not help |
| **Solid Queue** in Puma | [If the queue ends, the plugin stops Puma](https://github.com/rails/solid_queue#puma-plugin) | [A short outage of the database took down the web server](https://github.com/rails/solid_queue/issues/512), which surprised its users. So the choice must be visible, and `wisp_queue` already lives through such an outage |
| **Django** | Has only [`AppConfig.ready`](https://docs.djangoproject.com/en/6.0/ref/applications/#django.apps.AppConfig.ready) | People start threads there, although it runs for each command, `migrate` included. [They run twice, or once for each worker](https://dev.to/hitoshi1964/your-django-background-scheduler-is-probably-running-twice-heres-why-and-the-migrate-453c). Here work belongs to serving, not to loading |
| **Laravel Octane** | [`Octane::tick('name', …)->seconds(10)`](https://laravel.com/docs/13.x/octane#ticks-and-intervals), only with Swoole | A second way beside its scheduler. The page says nothing of stopping or failing |
| **Go** | [`errgroup`](https://pkg.go.dev/golang.org/x/sync/errgroup) cancels the others at the first error. [`Shutdown`](https://pkg.go.dev/net/http#Server.Shutdown) ends requests, and "does not attempt to close nor wait for" WebSockets | Good parts, and each program puts them together anew. The warning that `main` must wait for `Shutdown` shows what goes wrong |
| **Swift ServiceLifecycle** | [Services stop in reverse order](https://github.com/swift-server/swift-service-lifecycle/blob/main/Sources/ServiceLifecycle/Docs.docc/Adopting%20ServiceLifecycle%20in%20applications.md). If one returns, the group is cancelled, unless told otherwise | Closest to this. Regrets: [no limits by default](https://github.com/swift-server/swift-service-lifecycle/issues/207), so one deaf service kept a half-dead server alive. [The first error got lost](https://github.com/swift-server/swift-service-lifecycle/issues/206). [Restarting is asked for](https://github.com/swift-server/swift-service-lifecycle/issues/208) |
| **Kubernetes** | [Tells the pod and the balancers at the same time](https://kubernetes.io/docs/concepts/workloads/pods/pod-termination/) | The pause is needed even where nobody asks `/readyz` |

## Verification

- One test with both listeners, a slow request, an open socket and work that saves something compares the whole list of steps. In the prototype it passed 15 times out of 15.
- Tests for each `AfterFailure`, for work that returns early, for work that ignores `stop`, and for a listener that breaks.
- One test starts a real process and sends one and two signals.
- If `roost` does not get shorter with it, the design is wrong.

## Plan

1. `wisp.rest`, and `wisp_queue` uses the same text. Ask for it in Finch.
2. `Program` with `beside`, `once`, the order and the second signal. `run` and `serve` leave `Kernel`, and `wisp_cli.site` takes a `Program`.
3. `req.isStopping()`, `Health` and `pausing`.
4. `also`.
5. The starter checks its database in `Health`, and the guide says which limits must fit into which.

## Unresolved questions

1. **A type of its own, instead of `kernel.beside`?** Recommended: yes. A kernel that is only called in a test, or served inside, cannot then lose its work.
2. **Must `onFailure` always be given?** Recommended: yes. Solid Queue shows what a hidden choice costs.
3. **Is the pause 0 by default?** Recommended: yes. Only the one who runs the balancer knows the number.
4. **Is the exit status still 0 if work was cancelled because time was up?** Recommended: yes. The program did what it was told, and the log names the work. The same is true of requests that are cut off today.
5. **Does the private address close after the work, not with it?** Recommended: yes. Otherwise nobody can watch the longest part of stopping.
6. **Do restarts go on for ever, with a fixed pause?** Recommended: yes, at first. A limit needs two more numbers, and work can count for itself and use `.stopTheProgram`.

## Future possibilities

- Sending sockets away in batches during the pause, as Phoenix does. That needs a way to close one socket with 1001 while the server goes on.
- The same for a program without a server, so that `jobs:work` need not handle signals itself.

## What was checked

- **Run, on a Mac with Apple silicon:** the two outputs under *Motivation*. A trap in a task beside others ends the process with status 1. A loop that only calculates is cancelled.
- **Run, as a prototype** in a copy of `wisp`, 283 lines plus small changes to `Kernel`, `Request` and `Health`: everything under *The API*, on port 0. The order as in the table, with 503 on both addresses during the pause and on the private one while the work ended. All three kinds of failure, early ends, late work, a broken listener, one and two signals to a real process. `queue.run`, `timetable.run` and `sessions.sweep` as work. The 381 tests of `wisp` that existed before still pass.
- **Read:** the linked pages, issues and sources. The article on Django only as a search result.
- **Not tried:** Linux, a real load balancer, Kubernetes, a foreign call that never returns, work that fails while stopping, many sockets at once, and moving `wisp_cli`, `folio` or `roost` to it.

## What was built

As proposed, with these differences:

| | |
| --- | --- |
| `Step.listening(String)` | The address, `http://127.0.0.1:8080/`, so that a terminal makes a link of it. With a server that was already bound, only the port. `wisp_cli` used to say so before it had the port |
| `Program.routes()` | New, for the command `routes` |
| The starter | `serve` does its jobs and keeps its timetable, so a new project is one process. `worker` with `jobs:work` stays in `wisp_cli` for those who want another |
| `wisp_queue` | Keeps its own copy of `rest`, since it does not depend on `wisp` |
| `roost` | The scope, the counter and the loops of one second are gone. A failed sweep is logged and tried again after a minute |
| `folio` | `Folio.program` has the letters and the links as work, and the address for other servers with `also` |

- **Tests:** the whole order with both listeners, a slow request and an open socket. Each kind of failure, early ends, work that ignores `stop`, work that fails while stopping, and two real signals during a pause of an hour.
- **Tried:** folio as a process, stopped with `SIGTERM`. Its scenarios with three servers, cut links and crashes pass.
- **Not tried:** Linux, a real load balancer, Kubernetes, and a foreign call that never returns.

# RFC 0001: Jobs that hang, wait or cannot be read

**Status:** Implemented on 24 December 2026, with the recommended answers. How to use it is in the [README](../README.md). *Today* means Wisps `90d5b11` with the Finch installed on 24 December 2026. Code marked `ignore` shows the proposal, or is part of a longer program. The need comes from [the comparison](../../../docs/comparison/work.md).

**Built differently:**

- Limits and `Stuck.after` are a `time.Duration`.
- An unreadable job is logged once, by whoever finds it first, and not each minute.
- `Metrics.reading` was not needed, since `families` of RFC 0016 does the same. It shows the states of jobs so that their sum is right, while `Tally.waiting` includes those being done.
- Of several ways to name jobs, `jobs:cancel` and `jobs:retry` take exactly one, so that a slip cannot cancel everything. With several queues they refuse to guess.
- `timetable` is a method of its own, since a server can keep the timetable without the command `jobs:work`.
- `kind` is only in the column for jobs that were queued since. Cutting it from the JSON of older rows would need other SQL for each database.

## Summary

A job that never returns keeps its worker until the program ends. A server gives up jobs that only a newer server knows. A timetable entry changed from hourly to daily never runs again. This proposes:

1. **Each kind of job says how long an attempt may take**, or that it is `.unlimited`. The compiler asks for it. There is no default, because no number is right for all.
2. **A job that a program cannot read waits** for one that can. It is not given up.
3. **`cancel`** takes back jobs that wait, and stops those being done.
4. **Numbers**: how far behind the queue is, how long the longest attempt has taken, how many jobs nobody could read. `observe.Metrics` learns to show numbers of others.
5. **`revive(db, .kind("welcome"))`** and `jobs:retry --kind welcome`.
6. **A timetable in a time zone**, each day exactly once. Impossible times are refused. `withClock` for the queue.

Priorities and limits per key are left out.

```finch,ignore
impl wisp_queue.Performer for Crew {
    func limit(_ work: Work) -> wisp_queue.Limit {
        match work {
            case .welcome(_) => .milliseconds(60_000)
            case .rebuildSearch => .unlimited
        }
    }
    func perform(_ work: Work, _ turn: wisp_queue.Turn) -> Result<Void, wisp_queue.Setback> { … }
}
```

## Motivation

**Four jobs that hang stop a server.** `keep` renews the lease until `perform` returns ([work.finch:203](../src/work.finch#L203)), so no other server takes over either. This ran against SQLite in memory, with four workers and a takeover time of one second. The first four jobs sleep for an hour, the fifth adds a number:

```text
after 0.5 s
  job 1 {"case":"hang"} attempts 1 lease ends in 751 ms        (jobs 2 to 4 are the same)
after 6 s, six leases later
  job 1 {"case":"hang"} attempts 1 lease ends in 772 ms        (jobs 2 to 4 are the same)
the fifth job was done: false
job 1 of q, attempt 1: Outcome.interrupted
```

Nothing was logged until the program was told to stop. The jobs then went back with 0 attempts, so after a restart they hang again, without end.

**An older server gives up the jobs of a newer one.** While a new version is rolled out, both work on the same table. The old one answers "this program cannot read the job" and marks it as given up ([work.finch:175](../src/work.finch#L175)). In the same run, a program with another type of job drained the queue: 5 jobs, all given up at the first attempt. The README says to `revive` them. Nobody is told when.

**A changed entry never runs again.** This was found while writing this. A beat is saved as the count of moments since 1970 ([timetable.finch:27](../src/timetable.finch#L27)). Hours are counted to about 499,000 and days to 20,800, and an entry only runs if its count is higher than the saved one. `"tidy"` was made `.daily` after it had been `.hourly`, and then the clock went on by 400 days:

| Timetable today | Result |
| --- | --- |
| `.hourly` changed to `.daily` under the same name | queued **0 times in 400 days**, no error |
| two entries with one name, hourly and daily | the daily one never comes |
| `.daily(hour: 25, minute: 0)` | accepted, and means 1:00 |
| `.weekly(day: 9, …)` | accepted, and means Tuesday |

**What users wrote instead.** Folio turns events into log lines by hand, and they say "number 12" but not which kind ([caretaker.finch:91](../../../apps/folio/src/mail/caretaker.finch#L91)). Its `tidy` runs at 3:30 UTC, since there is nothing else. `jobs:retry` wants every number typed. The queue reads the machine's clock ([queue.finch:178](../src/queue.finch#L178)), so its tests sleep, and folio's tests build the queue a second time with no pauses.

## Guide-level explanation

### How long may it take?

Every kind of job says so, in `limit`. A new case in the enum does not compile until it has an answer. An attempt that passes its limit is stopped and counts as failed, so the usual pauses and the usual number of attempts follow. The error says `took longer than 60000 ms`.

Write `.unlimited` for work whose length you cannot know, such as rebuilding an index. If that hangs, it keeps its worker, and `longestMs` below shows it.

**A limit asks, it does not kill.** Finch stops the attempt at its next wait or its next turn of a loop:

| The job is | What happens at the limit |
| --- | --- |
| Waiting for a network, a timer, a lock | Stops at once |
| Calculating in a loop, or in a query of SQLite | Stops soon. Both were tried |
| In another call into native code | Goes on until that returns, and the worker with it |

In the last case the log gets `stuck`, and the lease is kept, so that no second server begins the same job beside it. If the job ends after all, its own answer counts: work that was done is not done again. Give such a call a limit of its own, or run it as a child process. What a stopped job did before stays done. As ever, write jobs so that a second time does no harm.

### Changing a kind of job

During a rollout, an old server puts back what it cannot read, for as long as `takingOver` says (a minute), and it is no attempt. Then any server may take it. So:

- **To add a case**, just add it.
- **To change what a case holds**, add a new case and keep the old one until `jobs` shows that none waits. The same goes for removing one. GitLab has [such rules](https://docs.gitlab.com/development/sidekiq/compatibility_across_updates/) for Sidekiq.

A job that no program can read any more waits and is counted as `unreadable`. Cancel it with `jobs:cancel --kind`, or start a program that knows it.

### Taking jobs back

```finch,ignore
queue.push(tx, .remind(visit: id), Terms.after(milliseconds: hours * 3_600_000).once(f"reminder-{id}"))?
let gone = queue.cancel(tx, once: f"reminder-{id}")?      // the visit was called off
if gone.running > 0 { … }                                   // it may have been sent
```

In a transaction, the job is only taken back if the rest is saved. A program names what it may want to cancel with `once`. An operator uses numbers and kinds: `queue.cancel(db, .ids([12]))`, `queue.cancel(db, .kind("remind"))`.

A job that is being done is stopped within a quarter of the takeover time, 15 seconds as a rule, with the same limits as above.

### Watching

```finch,ignore
let metrics = observe.Metrics.new().reading {
    guard let tally = queue.tally(db).ok() else { return [] }
    return [observe.Reading.gauge("jobs_behind_seconds", Float64(tally.behindMs) / 1000.0, help: "How long the job due longest has waited.")]
}
```

`jobs_behind_seconds` is the number to set an alarm on. It rises when workers hang, when there are too few and when none runs. A job for next week does not raise it. Every server reports the same table, so take the maximum over servers and not the sum.

**Do not use it for `/readyz`.** All servers share the queue, so all would be taken out of service together, and none of them would work faster for it.

```text
jobs                     12 waiting, 4 being done (the longest for 3 h), 0 unreadable, 310 given up. 2 min behind
jobs:retry --kind welcome          jobs:retry --all          jobs:cancel 12          jobs --queue mail
```

### Times of day

```finch,ignore
let berlin = datetime.TimeZone.iana("Europe/Berlin")?
wisp_queue.Timetable<Work>.new(queue, in: berlin)
    .add("tidy", .daily(hour: 2, minute: 30), .tidy)
```

The zone has to be named, `datetime.TimeZone.utc()` included. **A daily entry runs once on every date.** On the day when 2:30 is left out it runs at 3:30. On the day when 2:30 comes twice it runs at the first. `minutes` and `hourly` go by elapsed time and ignore the zone, so an hourly entry runs 23 or 25 times on those days. Its minute is that of UTC, which in India is half an hour off the wall clock.

## Reference-level explanation

```finch,ignore
pub enum Limit { case milliseconds(Int); case unlimited }
pub enum Which { case all; case kind(String); case ids([Int]) }
pub struct Cancelled { pub let waiting: Int; pub let running: Int }
pub struct Tally { waiting, running, unreadable, failed, behindMs, longestMs }   // all Int
pub struct Scheduled { pub let name: String; pub let last: Int?; pub let next: Int }
trait Performer { func limit(_ job: Self.Job) -> Limit; … }      // new, required
trait JobLog    { func stuck(_ event: Stuck); … }                // new, required
enum Outcome    { …; case cancelled; case unreadable }
func revive(_ db: DB, _ which: Which) -> Result<Int, sql.SqlError>       // was: _ ids: [Int]
func cancel(_ db: DB, _ which: Which) -> Result<Cancelled, sql.SqlError>
func cancel(_ db: DB, once key: String) -> Result<Cancelled, sql.SqlError>
func withClock<C: datetime.Clock>(_ clock: C) -> JobQueue<J>
Timetable.new(_ queue: JobQueue<J>, in zone: datetime.TimeZone)
func plan(_ db: DB) -> Result<[Scheduled], sql.SqlError>
```

### What counts as an attempt

| Outcome | Counts | Then |
| --- | --- | --- |
| Failed, or passed its limit | Yes | Pause and again, or given up after the last |
| The server died | Yes, as today | Another takes over. Otherwise a job that kills servers would do so for ever |
| The server is stopping | No, as today | Another may take it at once |
| Unreadable | No | Again after the takeover time |

### Limits

`perform` runs inside `tasks.withTimeout`, on the same task as today, so nothing new has to be `Send`. A late result would be dropped by `withTimeout`. The block therefore writes its answer to a variable of the caller first, and that is used if it is there. `keep` renews the lease until `perform` has really returned, and calls `stuck` once, at the first renewal after the limit. So a limit and the lease can never contradict each other, however they are set.

### Cancelling

`cancel` deletes rows, first those without a lease and then the rest, which gives the two counts. Nothing new is needed to stop a running job: its next renewal finds no row, and `keep` already stops the attempt then. The log says `.cancelled` instead of `.lost`. If the job ends before that, it has been done, and its effects stay. A cancelled job leaves no row. One that was given up is not cancelled but forgotten.

### Rows

`wisp_jobs` gets `kind`, `unreadable_at` and `begun_at`. `kind` is the name of the case, cut from the JSON when a job is pushed. It is empty if `J` is no enum. `JobEvent`, `Failure` and `Stuck` carry it, so a log can name the kind without telling what is in a job.

`wisp_beats` stores **the moment** an entry was last queued for, in milliseconds, and no longer a count. A later moment is later whatever the entry says, which repairs the changed entry. The old counts cannot be converted, so the table starts afresh, and each entry waits for its next moment. `migration()` becomes `migrations()`, with a second one for this.

### Time

For a day and an hour, `zone.resolveLocal` with its usual rule gives one moment: moved on by what was left out, or the first of two. The latest such moment that has passed is compared with the saved one. No offset is kept from an earlier day. That was [Oban's mistake](https://github.com/oban-bg/oban/issues/1525) in October 2026.

`add` traps for an impossible time, for `.minutes(0)` and for a name that is there already, after printing which entry it was. The timetable is built when the program starts, so this is seen at once. `observe.Metrics.withBuckets` treats wrong numbers in the same way. `TimeZone.iana` reads the zones of the machine and answers with an error if a small container has none.

The clock of the queue decides what is due, leased and behind. Waiting between two looks stays real. A test pushes with one clock and drains with a later one, so folio's second queue without pauses is not needed.

### What goes where

| | |
| --- | --- |
| `wisp_queue` | Everything that is not in the rows below |
| `wisp` | `observe.Metrics.reading` and `observe.Reading`. The closure runs when the page is asked for |
| `wisp_cli` | `jobs`, `jobs:retry` and `jobs:cancel` with `--kind`, `--all` and `--queue`, and `timetable`, which prints `plan`. `--queue` is needed because `Console` refuses two commands with one name. They follow [RFC 0008](../../wisp/rfcs/0008-settings.md) for their settings |
| The application | The limits, the zone, alarms, and which numbers `/metrics` shows |
| The standard library | **Nothing.** `withTimeout`, `TimeZone` and `Clock` are there. What happens to 2:30 is a choice for timetables, not a standard |

## Drawbacks

- Every `Performer` gets a second method. For the starter that is one line, and for a program with many kinds a `match` that somebody has to think about. A limit that is too short makes a slow job fail five times.
- Jobs of a kind that nobody knows stay until somebody looks at a number. One that was queued with `once` also keeps its key, so the same key cannot be queued again.
- During a rollout a new job can wait a minute or more if old servers find it first.
- `kind` depends on how Finch writes an enum as JSON, so a test has to hold it.
- With 100,000 jobs waiting, `tally` takes 19 ms (debug build, SQLite, M5 Max). For a page read every 15 seconds that is fine. Folio also calls it before it accepts a letter, and has at most 1,000.

## Rationale and alternatives

- **Do nothing.** Any call without a limit of its own can stop all jobs, silently.
- **A limit for all, on by default**, as the comparison proposed. It is the usual choice: a minute in Laravel and River. But the number would be invented. A backup that takes ten minutes would work in a test and fail five times in production. Without a verified reason we set no limit, and here the honest reason exists only for each kind.
- **No limit by default, and a setting**, as in Oban. Whoever has not met the problem does not know that there is a question.
- **Let the lease lapse at the limit.** Then two servers do the job at once, and the first worker is still gone.
- **Give up unreadable jobs after a day.** A rollout can be stopped halfway for longer, and a waiting row costs nothing. Or **let a server take only kinds it knows**: that needs a list of the cases, which Finch does not give, and a case can keep its name and change what it holds.
- **Priorities.** A second `JobQueue` with a `Shift` of its own does more: long jobs cannot take the workers of urgent ones. Priorities cannot promise that, since a long job of low priority that has begun holds its worker. No program here needs either.
- **A limit per key**, such as two jobs per customer. No program here needs it. `once` covers "not two at a time". Solid Queue [warns](https://github.com/rails/solid_queue#concurrency-controls) that its version is costly and suggests a queue with few workers.
- **Only UTC**, as Laravel [advises](https://laravel.com/docs/13.x/scheduling#timezones), since a task in a zone can run twice or not at all. It asks "is it 2:30 now?". We ask "which moment was the last?", so neither can happen.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Oban** | [`timeout/1`](https://oban.hexdocs.pm/Oban.Worker.html) for each worker, by default `:infinity`. A timeout is an ordinary failure. [`cancel_job`](https://oban.hexdocs.pm/Oban.html) kills a running job. [Oban Pro](https://oban.pro/docs/pro/overview.html) sells limits across servers, rates and deadlines | The limit belongs to the kind and may depend on the job. Erlang can kill, Finch can only ask |
| **River** (Go) | [One minute by default](https://riverqueue.com/docs/reliable-workers), `-1` for none. It can only cancel a context too, and later added a [handler for stuck jobs](https://riverqueue.com/blog/go-stuck-jobs). A running job that [ends well](https://riverqueue.com/docs/cancelling-jobs) before it notices the cancelling counts as done | The closest to us. Hence `stuck`, and a late answer that counts |
| **Laravel** | [60 seconds](https://laravel.com/docs/13.x/queues#timeout), by ending the whole worker. It must be shorter than `retry_after`, or a job runs twice. Sockets may ignore it. `queue:retry all` | Two numbers that must fit together will not. Our lease is renewed, so there is only one |
| **Celery** | With Redis, a job not acknowledged within [the visibility timeout](https://docs.celeryq.dev/en/stable/getting-started/backends-and-brokers/redis.html), an hour, is handed out again. [Open since 2016](https://github.com/celery/celery/issues/3430). `acks_late` decides whether a crash loses the job or repeats it. Its guide says that a task that blocks [may stop the worker](https://docs.celeryq.dev/en/stable/userguide/tasks.html) | Never take "long" for "dead". A lease that is renewed tells them apart |
| **Sidekiq** | No limit. [Advises](https://github.com/sidekiq/sidekiq/wiki/Problems-and-Troubleshooting) one for each network call, and warns of Ruby's `Timeout`. Failed jobs are tried 25 times in about [20 days](https://github.com/sidekiq/sidekiq/wiki/Error-Handling) | Stopping code anywhere is dangerous. Finch stops only at waits and loops, and cleans up |
| **Solid Queue** | No limit. Its [README](https://github.com/rails/solid_queue) says that a stuck job stays claimed while its process lives, and that a watchdog is yours to write. Queues come before priorities, and it advises using one of the two | The same hole as ours, and a reason to offer only queues |
| **Django 6** | [Priority, queue and `run_after`](https://docs.djangoproject.com/en/6.0/ref/tasks/). Its pages name no limit and no cancelling, and leave the worker to others | An interface without a worker cannot promise what matters |
| **Quartz** | A daily 2:15 is [skipped](https://www.quartz-scheduler.org/documentation/2.3.1-SNAPSHOT/faq.html) on the day it does not exist, and fires once when it comes twice | We take the second half. A backup that is left out once a year is a surprise |
| **JobRunr** | Deleting a running job [interrupts its thread](https://www.jobrunr.io/en/documentation/background-methods/deleting-jobs/), which takes up to one poll. A job whose method is gone fails | The same delay as ours |

## Verification

- The program above, with limits, does the fifth job and gives up the four after their last attempt.
- A job in native code passes its limit: `stuck` once, one attempt, no second server, and its own answer counts.
- Cancelling before, during and at the end of an attempt, and in a transaction that is undone. On all three databases, since a renewal may have to wait for the transaction.
- Two programs with different enums on one queue: every job is done, and none is given up.
- For every zone of the machine and a year in steps of five minutes, each date comes once. An entry changed between all four forms of `Every` goes on.

## Plan

1. The timetable: moments instead of counts, refusals, `withClock`. This repairs a bug, so it comes first. `withClock` is also a step of [RFC 0005](../../wisp/rfcs/0005-testing.md).
2. `limit`, `stuck` and unreadable jobs, with the new columns.
3. `cancel`, `Which` and the larger `Tally`. Then the zone and `plan`.
4. `Metrics.reading` in `wisp`, unless [RFC 0016](../../wisp/rfcs/0016-watching-a-program.md) is accepted, whose `families` replace it, and the commands in `wisp_cli`.

## Unresolved questions

1. **Must every kind name a limit, or is `.unlimited` the default?** Recommended: every kind must. It costs a line and invents no number.
2. **Does an unreadable job wait for ever?** Recommended: yes, and it is counted.
3. **Is the zone required, or UTC if left out?** Recommended: required. Whoever reads `hour: 3` should see whose three o'clock it is.
4. **Should a moment be left out while the job of the last one still waits?** Recommended: not now. If no worker runs for a day, `.minutes(10)` queues 144 equal jobs. `once` would prevent that, but an unreadable job would then block its entry.

## Future possibilities
`Limit` with a `Duration`, when `withTimeout` takes one, as [Finch plans](../../../../finch-lang/docs/rfcs/open/timeouts.md). When Finch has defaults that are lists or structs, `Timetable` and `JobQueue` get shorter. Nothing here waits for that.

## What was checked

- **Run, today's code:** the jobs that hang, the five unreadable jobs, and the four rows about the timetable, in a copy of the package with a test added.
- **Run, a prototype** in a copy of the package, on SQLite: `limit` with jobs that sleep and that loop (limit 200 ms, the fifth job done after 210), a password hash that passed its limit of 200 ms and was done once after about 1.4 s with `stuck` logged, `cancel` of a waiting and a running job (stopped after 40 ms with a takeover time of 400), `revive` by kind, an old and a new program on one queue, `behindMs`, `withClock`, and the changed entry. The older unit tests passed too, one with a looser check of `Tally`. Those for unreadable jobs and for the timetable were taken out, since their rules change, and so was `tests/databases.finch`.
- **Run, times of day:** seven times of day in six zones, Lord Howe with its half hour among them, a year in steps of five minutes: 365 dates, each once. In Berlin 2:30 became 3:30 on 29 March 2026, and on 25 October it was the first of the two.
- **Run, only its shape:** `Metrics.reading` with a closure, in a program of its own.
- **Read:** the linked pages, most through a tool that summarises them. River's page on stuck jobs, JobRunr and GitLab only as search results.
- **Not tried:** PostgreSQL and MySQL, several servers at one new timetable, the second migration, `cancel` against a renewal in an open transaction, `plan`, weekly moments across a change of clocks, the commands, and folio or the starter with the new crate.

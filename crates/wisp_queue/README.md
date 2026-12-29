# wisp_queue

Work that is done later, kept in the program's own database. It needs `wisp_orm` and no other server.

```finch,ignore
enum Work: Encode, Decode {
    case welcome(email: String)
    case resize(image: String)
}

struct Crew { let mailer: Mailer }

impl wisp_queue.Performer for Crew {
    func limit(_ work: Work) -> wisp_queue.Limit {
        match work {
            case .welcome(_) => .within(time.Duration.minutes(3))
            case .resize(_) => .unlimited
        }
    }

    func perform(_ work: Work, _ turn: wisp_queue.Turn) -> Result<Void, wisp_queue.Setback> {
        match work {
            case let .welcome(email) => self.mailer.greet(email).mapError { e in .again(f"{e}") }
            case let .resize(image) => resize(image).mapError { e in .never(f"{e}") }
        }
    }
}

let queue = wisp_queue.JobQueue<Work>.new("default")
_ = queue.push(db, .welcome(email: "ada@example.org"))?
queue.run(db, Crew(mailer: mailer), wisp_queue.Shift.new(), until: stop)
```

In a server, `run` is work beside it: `wisp.Program.new(kernel).beside("jobs", onFailure: .stopTheProgram) { stop in ... }`.

- **All kinds of work are one enum.** If a new case is not handled in `perform`, the program does not compile.
- **A job can be part of a transaction.** Push it with the transaction, and it exists only if the rest was saved.
- **Any number of servers can work on one queue.** Each job goes to one of them. If that server dies, another takes over after a minute, or whatever `takingOver` says.
- **Failures are tried again** after 15 seconds, 45 seconds and so on, five times in all. Then the job is kept with its error. See `failures`, `revive` and `forget`.
- **Every kind of work says how long an attempt may take**, or that it is `.unlimited`. There is no default, since no number is right for all. An attempt that takes longer has failed and is tried again. It stops at its next wait or turn of a loop. In one long call into native code it goes on until that returns: the log then says `does not stop at its limit`, no other server begins the job, and if it ends well it counts as done. `.unlimited` work that hangs keeps its worker, and only `longestMs` of the tally shows it.
- **A job can be taken back**, see [Taking jobs back](#taking-jobs-back).
- **Stopping loses nothing.** Jobs in progress get `grace` to finish, and the rest go back into the queue.

Add all of `wisp_queue.migrations()` to the migrations of the program.

## Taking jobs back

```finch,ignore
_ = queue.push(tx, .remind(visit: id), Terms.after(milliseconds: ms).once(f"reminder-{id}"))?
let gone = queue.cancel(tx, once: f"reminder-{id}")?      // the visit was called off
if gone.running > 0 { … }                                 // it may have been sent
```

In a transaction, the job is only taken back if the rest is saved. A program names with `once` what it may want to take back. By hand it is easier by number or kind: `queue.cancel(db, .ids([12]))`, `.kind("remind")` or `.all`. `revive` takes the same. The kind is the name of the case. Jobs that were queued before 24 December 2026 have none.

A job that is being done is stopped within 15 seconds, a quarter of what `takingOver` says, in the same way as at its limit. What it did before stays done.

## Changing a kind of job

During a release, old and new servers work on one queue. An old one puts back what it cannot read for a minute, or for what `takingOver` says. That is no attempt, so the job waits for a server that knows it, however long.

- **To add a case**, just add it.
- **To change what a case holds**, add a new case, and keep the old one until none of them waits. The same goes for removing one.

A job that no program can read any more is counted as `unreadable`. Take it back by its kind. If it was queued with `once`, its key stays taken until then.

## Starting at once

Workers with nothing to do ask the database every second, so a job waits half a second on average. On PostgreSQL they can sleep instead, and be told:

```finch,ignore
let queue = wisp_queue.JobQueue<Work>.new("default").waking(through: pool)
```

- **Give it to the queue everywhere**, in what queues jobs as well as in what does them. `push` sends the hint and `run` listens for it.
- **A job then begins within milliseconds of the commit**, and idle workers leave the database alone. Two idle servers sent 80 statements in ten seconds before, and none after.
- **A hint is only a hint.** Jobs for later begin in time without one. If one gets lost, or a program without `waking` queued the job, it begins within half a minute.
- **If listening does not work**, for example through PgBouncer, the log says so and the workers ask as often as `Shift.polling` says. `PostgresPool.listening(with:)` takes the direct address.
- **It costs** one connection for each pool, and a second statement for each `push`. With nothing else in the transaction, 30 to 45 percent fewer jobs can be queued in a second (6,000 instead of 10,000 from 16 tasks, on a busy laptop). PostgreSQL also lets transactions that send hints commit only one after another. A `push` inside a transaction therefore limits how many of those a server commits: about 3,700 a second here, against 19,000 without hints, and fewer on a slow disk. A program that needs more leaves `waking` out.

SQLite and MySQL cannot tell anybody, so there it changes nothing.

## Set times

```finch,ignore
let berlin = datetime.TimeZone.iana("Europe/Berlin")?
let timetable = wisp_queue.Timetable<Work>.new(queue, in: berlin)
    .add("tidy", .daily(hour: 2, minute: 30), .tidy)
timetable.run(db, shift, until: stop)      // on every server
```

- **The zone has to be named**, also when it is `datetime.TimeZone.utc()`. A small container may have no others.
- **A daily entry runs once on every date.** On the day when 2:30 is left out it runs at 3:30, and on the day when 2:30 comes twice, at the first. `.minutes` and `.hourly` go by elapsed time in UTC.
- An entry can get another time under the same name. A new one waits for its first moment. If no server runs when a moment comes, its job is queued once at the next start.
- `.minutes(n)` needs a positive interval that fits in an `Int` when counted in milliseconds. An invalid interval, an hour such as 25 or a name used twice stops the program when it starts.
- `timetable.plan(db)` says when each was queued last and will be next.

## Watching it

- **`queue.tracing(current)`** keeps the trace of the request with each job, so all lines of a job have the id of the request that queued it. Pass the key that the kernel has, and a logger that reads it: `JobLines.to(logger.withAttrs(from: { trace.traceAttrs(current.value()) }))`. All parts of a program that queue or do jobs need it. Without it the id is lost, and nothing says so.
- **`queue.families(db, prefix: "mail")`** gives the numbers for a page of `wisp_metrics`: how many jobs there are in each state, `mail_jobs_behind_seconds` and `mail_jobs_longest_seconds`. **Set an alarm on the first of these two.** It grows when nobody does the jobs, when there are too few workers and when they hang. A job for next week does not raise it. Every server says the same, so take the greatest and not the sum. Do not use it for `/readyz`, or all servers would be taken out of service together.
- **`queue.tally(db)`** has the same numbers, and `JobEvent`, `Stuck` and `Failure` name the kind of a job, but nothing that is in it.

## Things to know

**A job can be done twice.** A server can die after the work and before it writes that down. `turn.id` is the same each time, so use it to notice.

| To | Write |
| --- | --- |
| Wait first | `queue.push(db, job, Terms.after(milliseconds: 60_000))` |
| Have only one waiting | `queue.push(db, job, Terms.now().once("rebuild-search"))` |
| Do what is due and stop | `queue.drain(db, crew, shift)`, for tests |
| Move the time in a test | `queue.withClock(clock)`, with a `datetime.ManualClock` |

The clocks of the servers must agree much better than the takeover time. The tests have run on SQLite, PostgreSQL 17 and MySQL 8.4.

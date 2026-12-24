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
- **Every kind of work says how long an attempt may take**, or that it is `.unlimited`. There is no default, since no number is right for all. An attempt that takes longer has failed and is tried again. It stops at its next wait or turn of a loop. In one long call into native code it goes on until that returns: the log then says `does not stop at its limit`, no other server begins the job, and if it ends well it counts as done. `.unlimited` work that hangs keeps its worker, and nothing says so.
- **Stopping loses nothing.** Jobs in progress get `grace` to finish, and the rest go back into the queue.

Add all of `wisp_queue.migrations()` to the migrations of the program.

## Watching it

- **`queue.tracing(current)`** keeps the trace of the request with each job, so all lines of a job have the id of the request that queued it. Pass the key that the kernel has, and a logger with it: `Shift.new(log: JobLines.to(observe.tracedLogger(logger, by: current)))`. All parts of a program that queue or do jobs need it. Without it the id is lost, and nothing says so.
- **`queue.families(db, prefix: "mail")`** gives the numbers for a page of `wisp_metrics`: how many jobs wait and were given up, and `mail_jobs_behind_seconds`, which grows when nobody does the jobs.

## Things to know

**A job can be done twice.** A server can die after the work and before it writes that down. `turn.id` is the same each time, so use it to notice.

| To | Write |
| --- | --- |
| Wait first | `queue.push(db, job, Terms.after(milliseconds: 60_000))` |
| Have only one waiting | `queue.push(db, job, Terms.now().once("rebuild-search"))` |
| Do what is due and stop | `queue.drain(db, crew, shift)`, for tests |
| Move the time in a test | `queue.withClock(clock)`, with the `MovingClock` of `wisp_testing` |
| Queue a job at set times | `Timetable.new(queue).add("tidy", .hourly(minute: 10), .tidy)`, then `run` it on every server |

Times of day are in UTC, and one that does not exist, such as hour 25, stops the program when it is added. An entry can get another time under the same name. If no server runs when a moment comes, its job is queued once at the next start.

A case that is renamed or removed leaves jobs that nobody can read. Such a job is tried again like any other that failed, since a newer server may know it, and is then kept, so an older program can `revive` it. If servers are replaced over more than ten minutes, let the new ones learn a case before anybody queues it.

The clocks of the servers must agree much better than the takeover time. The tests have run on SQLite, PostgreSQL 17 and MySQL 8.4.

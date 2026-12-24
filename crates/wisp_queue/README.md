# wisp_queue

Work that is done later, kept in the program's own database. It needs `wisp_orm` and no other server.

```finch,ignore
enum Work: Encode, Decode {
    case welcome(email: String)
    case resize(image: String)
}

struct Crew { let mailer: Mailer }

impl wisp_queue.Performer for Crew {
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
- **Stopping loses nothing.** Jobs in progress get `grace` to finish, and the rest go back into the queue.

Add `wisp_queue.migration()` to the migrations of the program.

## Things to know

**A job can be done twice.** A server can die after the work and before it writes that down. `turn.id` is the same each time, so use it to notice.

| To | Write |
| --- | --- |
| Wait first | `queue.push(db, job, Terms.after(milliseconds: 60_000))` |
| Have only one waiting | `queue.push(db, job, Terms.now().once("rebuild-search"))` |
| Do what is due and stop | `queue.drain(db, crew, shift)`, for tests |
| Queue a job at set times | `Timetable.new(queue).add("tidy", .hourly(minute: 10), .tidy)`, then `run` it on every server |

Times of day are in UTC. If no server runs when a moment comes, its job is queued once at the next start.

A case that is renamed or removed leaves jobs that nobody can read. They are given up at once and kept, so an older program can `revive` them.

The clocks of the servers must agree much better than the takeover time. The tests have run on SQLite, PostgreSQL 17 and MySQL 8.4.

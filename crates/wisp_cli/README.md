# wisp_cli

Two things: a program that starts new projects, and the commands those projects have.

## Start a project

From a checkout of this repository:

```sh
finch run -p wisp_cli --bin wisp -- new ../birds
cd ../birds
finch test
finch run -- migrate
finch run -- serve          # http://127.0.0.1:8080/
```

The project has a page with a form, a table, a migration, a job that runs after each entry, one that runs every morning, and tests. It uses SQLite. Its `finch.toml` names the checkout by its full path, so change that if you move it.

It is a copy of [`starter`](starter/src/lib.finch), which is tested here with everything else.

## Commands

```finch,ignore
func main() -> Result<Void, wisp_cli.Failure> {
    wisp_cli.Console.new("birds", about: "Who saw which bird")
        .site(address: "127.0.0.1:8080") { .ok(wisp.Program.new(kernel()?)) }
        .database(migrator()) { open() }
        .jobs(queue()) { open() }
        .command("greet", about: "Say hello", options: { spec in spec.arg(cli.Arg.required("name")) }, action: { given in
            print("Hello, " + given.arg("name"))
            return .ok(())
        })
        .run()
}
```

| Method | Commands |
| --- | --- |
| `site` | `serve`, `routes` |
| `database` | `migrate`, `migrate:status`, `migrate:sql`, `migrate:undo` |
| `jobs` | `jobs`, `jobs:retry`, `jobs:forget` |
| `worker` | `jobs:work` |
| `routes` | `routes`, for a program that adds its own `serve` |
| `command` | one of your own |

- The closures run only when a command needs them, so `birds --help` opens no database.
- `migrate:undo` deletes tables with their data, so it only says what it would do until you add `--yes`.
- `serve` does not migrate. Run `migrate` before starting a new version.
- `jobs` and `worker` can be used once in a program, for one queue. The server can do the jobs itself, as in the starter, or another process with `worker`: `.worker(queue(), timetable(), wisp_queue.Shift.new(), performer: { .ok(crew()) }, open: { open() })`. The second is for jobs that need much memory or could trap, since a trap ends the whole process.
- A `Failure` that `main` returns goes to standard error, and the program ends with status 1. In a test, call `console.run(["greet", "Ada"])`.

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

The project has a page with a form, a table, a migration, a job that runs after each entry, one that runs every morning, and tests. The tests visit it as a browser would, with [`wisp_testing`](../wisp_testing/README.md). It uses SQLite. Its `finch.toml` names the checkout by its full path, so it builds on your machine only.

**For a project that others build too**, give the address of a repository that has `wisp`:

```sh
finch run -p wisp_cli --bin wisp -- new ../birds --git https://example.org/wisps
```

The project then uses the newest release there, which is a tag such as `v0.1.0`. A repository without one gives its newest commit, by its exact hash. Commit `finch.toml` and `finch.lock`. `finch update wisps` takes a newer one, but no release with another first number. The files of the project come with the program `wisp`, so `target/release/wisp new` works without a checkout. To work on `wisp` and the project together, write a `finch.local.toml` beside `finch.toml` and keep it out of git:

```toml
[sources.wisps]
path = "../wisps"
```

It is a copy of [`starter`](starter/src/lib.finch), which is tested here with everything else.

**The program carries its files.** `[files]` in `finch.toml` puts the folder `public` into it, so one file is all that a server needs. While you work on a style, start it with `BIRDS_FILES=public`. Then it reads the folder when it starts, and nothing is built. Whoever has the program can read what is in that folder.

## Settings

One closure reads everything the program can be told into a struct of its own:

```finch,ignore
func birds(_ s: wisp_cli.Settings) -> Birds {
    Birds(
        site: s.site,
        database: s.text("database", .here("birds.sqlite"), help: "where sightings are kept"),
        greets: s.flag("greets", .always(true)),
        key: s.key("key", help: "signs the links in mail"),
        mail: s.optional("mail") {
            Mail(host: s.text("mail.host", .required), port: s.int("mail.port", .always(587), from: 1, to: 65_535), password: s.secret("mail.password"))
        }
    )
}
```

| In the file | Variable | Option |
| --- | --- | --- |
| `database = "…"` | `BIRDS_DATABASE` | `--database` |
| `[mail]`, `host = "…"` | `BIRDS_MAIL_HOST` | `--mail-host` |

- The option wins, then the variable. The file is read only if `--settings` or `BIRDS_SETTINGS` names it.
- **The closure may only build the value.** It runs to its end with stand-ins for what is wrong, so that every mistake is reported at once. Read every setting each time, never under an `if`.
- `.always(x)` holds everywhere, `.here(x)` only while there is no `public-address`, and `.required` means that there is no default.
- `s.list("peer", rule)` applies the rule to each entry in order. Both the program and the `settings` command get the values the rule returns, including any trimming.
- `secret` gives a `mem.Secret`, and `key` a `security.KeyRing`, which reads only what `birds keys:new` printed. Both come from the variable or from the file that `<name>-file` names, never from an option or the settings file, so that one can be committed.
- `listen`, `public-address` and `trusted-proxies` are there in every program, as `s.site`.

**`public-address` tells a real server from work on this machine.** Without one, a program listens and answers on this machine only, and makes up its keys. With one, such as `https://birds.example`, whatever is `.here` has to be set, `site.overHttps()` is true and links begin with `site.origin()`. Use `site.layers(on: kernel)` after the access log.

`birds settings` says which values hold and where each came from. In a test, `wisp_cli.read("birds", wisp_cli.Sources.environment([…]), birds)` reads them without touching the process.

## Commands

```finch,ignore
func main() -> Result<Void, wisp_cli.Failure> {
    wisp_cli.Console.new("birds", about: "Who saw which bird", birds)
        .site(program)
        .database(migrator(), expecting: tables(), open)
        .jobs(queue(), open)
        .command("greet", about: "Say hello", options: { spec in spec.arg(cli.Arg.required("name")) }, action: { settings, given in
            print("Hello, " + given.arg("name"))
            return .ok(())
        })
        .run()
}
```

`program` and `open` are functions that take a `Birds`. They may fail with anything that can be printed.

| Method | Commands |
| --- | --- |
| always | `settings`, `check`, `keys:new` |
| `site` | `serve`, `routes` |
| `database` | `migrate`, `migrate:status`, `migrate:sql`, `migrate:undo` |
| `jobs` | `jobs`, `jobs:retry`, `jobs:cancel`, `jobs:forget` |
| `timetable` | `timetable`, when each entry was queued last and will be next |
| `worker` | `jobs:work` |
| `routes` | `routes`, for a program that adds its own `serve` |
| `command` | one of your own |

- `usually("serve")` names the command to do if none is given.
- `migrate:sql` prints what `migrate` would send now, with a remark above each step that people would notice. [Migrations while people work](../wisp_orm/README.md#while-people-work) says what to do about it.
- `migrate:undo` deletes tables with their data, so it only says what it would do until you add `--yes`.
- `serve` does not migrate, and refuses to start while a migration waits. So does `jobs:work`, and a command of your own with `starting: true`.
- `jobs:retry` and `jobs:cancel` take the numbers of jobs, `--kind welcome` or `--all`. Call `jobs` once for each queue. With several, these commands want `--queue`.
- `worker` can be used once in a program. The server can do the jobs itself, as in the starter, or another process with `worker`: `.worker(queue(), timetable(), wisp_queue.Shift.new(), performer: crew, open: open)`. The second is for jobs that need much memory or could trap, since a trap ends the whole process.
- A `Failure` that `main` returns goes to standard error, and the program ends with status 1. In a test, call `console.run(["greet", "Ada"], environment: [:])`.

## Before a release

Run `birds check` on the server, with the new program and the settings it will have, after `migrate` and before the restart. It changes nothing and ends with status 1 if something has to be settled:

```text
stop  migrations: 2_places is not made. Run birds migrate
warn  open-write: POST /signup has no guard
```

- With `expecting: tables()` it compares the models with the tables, once no migration waits, as [`wisp_orm.differences`](../wisp_orm/README.md#models-and-tables) does in a test. It also names migrations that were changed after they were made. Neither keeps a server from starting.
- It makes the program to look at its routes, so making it must not take a port or start work. That belongs in `beside`.
- A route that anyone may write to stands behind `wisp.OpenToAll`. A closure that refuses says so with `use("editors only", guards: true)`.
- `.check { settings in [wisp_cli.Finding.warn("mail", "…")] }` adds a finding of your own.

# RFC 0008: Settings, read once and checked

**Status:** Accepted on 24 December 2026 and **implemented**, see [What was built](#what-was-built). *Today* means wisps `4a972b9` with the Finch installed on 24 December 2026. The examples show what was proposed. *What was checked* says which parts ran in a prototype.

## Summary

Each program reads its variables, files and options by hand, and each makes mistakes doing so. This proposes one closure that builds the program's own struct, as `req.read` does for a request:

```finch,ignore
func birds(_ s: wisp_cli.Settings) -> Birds {
    Birds(
        site: s.site,
        database: s.text("database", .here("birds.sqlite"), help: "where sightings are kept"),
        key: s.key("key", help: "signs the tokens in forms")
    )
}
```

One name gives a line in a TOML file, the variable `BIRDS_DATABASE` and the option `--database`. If several are set, the option wins, then the variable. Every mistake is reported at once, with the place to correct it. All commands get the finished struct. A new command, `check`, says what is still wrong before a release. There are no profiles. One setting, `public-address`, tells a real server from work on this machine.

## Motivation

**`false` means true.** The starter, and so every new program, asks only whether the variable is there ([`main.finch:14`](../../wisp_cli/starter/src/main.finch)): `process.envVar("APP_HTTPS").isSome`. With `APP_HTTPS=false` that is `true`. We ran it.

**A missing secret is made up, also on a real server.** The starter prints one line and goes on (`main.finch:29-33`). With two servers behind one address, forms then fail at random.

**Everything is written several times.** Folio names each mail setting in a comment, as a field and once more for the environment ([`mail_settings.finch:5-11, 20-28, 56-64`](../../../apps/folio/src/mail/mail_settings.finch)). `proxies(_:)` is in both apps (`folio/src/main.finch:94`, `roost/src/main.finch:47`). Both stop at the first mistake. The TOML decoder does not even say which setting it was. For `host = 3`, `toml.decode` answers `invalid value: String`. That is the type it expected, not the name.

**Commands cannot be told anything.** Of the commands in [`builtins.finch`](../../wisp_cli/src/builtins.finch) that need a database, only `jobs` and its two relatives take options (line 87). `site`, `database` and `worker` take closures without arguments (13, 37, 129). So folio wrote its own `serve`, and roost does not use `wisp_cli`.

**Nothing notices what is missing before a release.** `serve` starts without its tables and does not say so.

## Guide-level explanation

**What it is modelled on**, as decided on accepting it: the [twelve factors](https://12factor.net/config), so whatever differs between two installations can come from the environment, and the same program runs everywhere. Ktor, for defaults that are written where the setting is declared, so a program starts without any configuration. figment, for knowing where each value came from and saying so. If a detail below is in doubt, these decide.

### A program

```finch,ignore
func main() -> Result<Void, wisp_cli.Failure> {
    wisp_cli.Console.new("birds", about: "Who saw which bird", birds)
        .site(kernel)
        .database(migrator(), open)
        .jobs(queue(), open)
        .worker(queue(), timetable(), wisp_queue.Shift.new(), performer: crew, open: open)
        .run()
}

func open(_ settings: Birds) -> Result<sqlite.SqlitePool, sql.SqlError> { sqlite.openPool(settings.database, maxConnections: 8) }
```

`kernel`, `open` and `crew` are functions that take a `Birds`. They may fail with any error that can be printed, so nobody has to turn errors into a `Failure`. Now `birds migrate --database other.sqlite` works, and so does `BIRDS_DATABASE=other.sqlite birds serve`.

The second argument of a setting says what holds if nobody sets it. `.always(587)` is a value for everywhere. `.here("birds.sqlite")` is one for work on this machine, and on a real server the setting is required. `.required` means everywhere.

**This machine, or a real server.** `public-address` is what people type to reach the program, such as `https://birds.example`. A program that has one is on a real server. Without one, it is on the machine of whoever is writing it. That one fact decides what used to be separate switches: `site.overHttps()` for cookies, `site.origin()` for links in mail, and whether `.here` holds. A new project starts without any settings. A server that was given an address and nothing else does not start, and says what it needs.

### Every mistake at once

```text
BIRDS_DATABASE or --database: is required on a real server, and public-address is set
secret in bad.toml: a secret may not stand in this file. Set BIRDS_SECRET or secret-file
greets in bad.toml: must be true or false
--mail-port: must be from 1 to 65535
BIRDS_MAIL_USERNAME: is empty. Leave it out instead
databse in bad.toml: is not a setting
```

A message never repeats the value.

### Secrets

```finch,ignore
key: s.key("key", help: "signs the tokens in forms"),
password: s.secret("mail.password"),
database: s.secret("database", here: "postgres://localhost/birds")
```

Each answers with a `mem.Secret<String>`, which cannot be printed or written to JSON. The value comes from `BIRDS_KEY`, or from the file that `key-file`, `BIRDS_KEY_FILE` or `--key-file` names. It is never an option, since everybody on the machine can read those, and never in the TOML file. So that file can be committed.

`key` is for what only this program uses. It needs 32 bytes, and on this machine it is made up at each start. `secret` is for what somebody else gave you. **An address with a password in it is a secret too.** Read as `text`, the command `settings` would show it.

### A group that may be missing

```finch,ignore
mail: s.optional("mail") {
    Mail(
        host: s.text("mail.host", .required, wisp_input.length(from: 1, to: 253)), port: s.int("mail.port", .always(587), from: 1, to: 65_535),
        username: s.text("mail.username", .required), password: s.secret("mail.password"),
        from: s.text("mail.from", .required, wisp_input.email())
    )
}
```

It is nil if nothing under `mail` is set anywhere. If something is, all of it has to be right. This replaces most of folio's 117 lines. What remains there is its own: choosing between SMTP and a folder.

### Which value holds, and what is missing before a release

```text
$ birds settings
database = other.sqlite  (BIRDS_DATABASE)
key = hidden  (key-file in birds.toml)
greets = false  (--no-greets)
mail.port = 587  (not set)

$ birds check
stop  migrations: 2_places is not made. Run birds migrate
warn  open-write: POST /signup has no guard
warn  mail: no mail server, so letters stay in a folder
```

`check` ends with status 1 if there is a `stop`. Run it on the server, with the new program and the settings it will have, after `migrate` and before the restart. The finding `mail` is the program's own, added with `.check { settings in … }`, which answers with a list of `Finding.stop(name, message)` and `Finding.warn(name, message)`.

## Reference-level explanation

### Names and order

| Name | In the file | Variable | Option |
| --- | --- | --- | --- |
| `trusted-proxies` | `trusted-proxies = "…"` | `BIRDS_TRUSTED_PROXIES` | `--trusted-proxies` |
| `mail.host` | `[mail]`, `host = "…"` | `BIRDS_MAIL_HOST` | `--mail-host` |

- The prefix is the name of the `Console`. There is one spelling for each place, and no other is accepted. Two names that give the same variable are a mistake in the program, reported at every start.
- Later wins: file, variable, option. That is all. A list is replaced as a whole and never joined.
- The file is read only if `--settings` or `BIRDS_SETTINGS` names it. Nothing is looked for in the current folder, and no `.env` is read. `.here` does what those are mostly used for.
- **An empty variable is a mistake.** `PUBLIC_ADDRESS=$TYPO` would otherwise turn a real server into one for local work.
- An unknown name in the file is a mistake. An unknown variable with our prefix is only a warning of `check`, because others make those as well: Kubernetes sets [`BIRDS_SERVICE_HOST` and `BIRDS_PORT`](https://kubernetes.io/docs/concepts/services-networking/service/#environment-variables) if there is a service called `birds`.
- `flag` takes `true` and `false`, and gives two options, `--greets` and `--no-greets`. `list` takes an array, a variable with commas, or an option several times.
- `BIRDS_KEY` together with `BIRDS_KEY_FILE` is a mistake, as in [PostgreSQL's image](https://github.com/docker-library/postgres/blob/master/docker-entrypoint.sh) for Docker. The line break at the end of the file is removed.

### Reading

```finch,ignore
pub enum Unset<T> {
    case required
    case always(T)
    case here(T)
}

pub func text(_ name: String, _ unset: Unset<String>, _ rule: wisp_input.Rule<String>, help: String = "") -> String
pub func value<T>(_ name: String, _ unset: Unset<T>, standIn: T, _ rule: (String) -> Result<T, wisp_input.Problem>, help: String = "") -> T
pub func read<S>(_ prefix: String, _ sources: Sources, _ build: (Settings) -> S) -> Result<Reading<S>, [Mistake]>
```

`int`, `flag`, `list`, `secret`, `key`, `optional` and `check` (a rule between settings) are alike. The closure works as in [RFC 0003](0003-validation.md). It always runs to its end, a stand-in takes the place of what is wrong, and a value with stand-ins never gets out. The rules are those of `wisp_input`.

**It runs twice.** The first run has no values and only lists the names, from which the options and `--help` are made. So it must read every setting each time. One that is read only under an `if` is found in the second run and reported.

`Sources` holds the options, the variables and the file as values. A test passes a dictionary and touches nothing global. Only `Console.run()` asks the process.

The console reads three settings before the closure and hands them over as `s.site`: `listen` (`127.0.0.1:8080` unless set, instead of `--address`), `public-address` (a scheme and a host), and `trusted-proxies`, checked by `security.TrustedProxies`, which replaces both `proxies(_:)`.

`Console` becomes `Console<S>`. The closures of `site`, `database`, `jobs`, `worker` and `routes` take an `S`, and that of `command` takes an `S` and the `cli.Matches`. The variant of `jobs` with `options:` goes away. All commands accept all settings. `birds jobs --help` lists its own options and then names `birds settings`, so that it stays short. `help` reads no settings.

### What `check` looks at, and what stops a start

| Finding | `check` | `serve` and `jobs:work` |
| --- | --- | --- |
| Any mistake in the settings, such as a key under 32 bytes, or none on a real server | Stop | **Refused**, as in every command |
| `listen` lets other machines in, and there is no `public-address` | Stop | **Refused**, as in every command |
| Migrations that were not made | Stop | **Refused** |
| No `public-address` | Stop | Starts, and says that it is for this machine only |
| `public-address` without `https` | Warn | Starts |
| `https`, and no `trusted-proxies` | Warn | Starts. Something before the program must speak HTTPS, and everybody has its address |
| A variable with our prefix that nobody reads | Warn | Starts |
| A route that writes and has no guard | Warn | Starts |
| Migrations the program does not know | Nothing | Starts. During a release, the old version sees the tables of the new one |

A start is refused only for what is certainly wrong. The rest can be intended, and a server that is restarted at night must come back. A program with its own `serve` gets the same refusals with `command("serve", …, starting: true)`.

`check` must not change anything. Today `Migrator.status` creates the table `wisp_migrations`. [RFC 0003 of `wisp_orm`](../../wisp_orm/rfcs/0003-checking-models.md) repairs that, and its `Migrator.ready(db)` only reads. **There is one such command.** With that RFC, `check` also compares the models with the tables, and reports migrations that were edited.

### Routes without a guard

`RouteInfo` has only the names of a route's middleware, and any program may choose names. So in `wisp`, `Middleware` gets `func isGuard() -> Bool { false }`. `SignedUrls`, `RequireUser` and the roles say true. `Authenticate` does not, since it lets strangers pass. `SameOrigin` does not either: it stands before all routes ([RFC 0015](0015-keys-and-forms.md)) and stops other sites, not strangers. If it counted, no route would ever be found. A closure says it with `use("editors only", guards: true)`. `RouteInfo` gets `isGuarded`. It counts global middleware too, which `routes()` leaves out today.

For a route that anyone may write to, `use(wisp.OpenToAll.new())` says so. It does nothing but answer true, and `routes` shows it. So nobody needs a list of silenced warnings. This finds a forgotten group. It does not prove that a guard is the right one, and it cannot see checks inside handlers. A kernel without `SameOrigin` is a finding of its own.

### Where the code goes

In `wisp_cli`, which then depends on `wisp_input`. The application keeps which settings there are, how the mailer is made from them, and what else has to be right before a release. Settings are never read again while running.

By the [three questions](README.md#what-makes-something-belong-in-the-standard-library), reading settings does not belong in `cli`. Other programs want it, but the order, the names and "this machine" are taste. Where a TOML value stands does belong in the standard library. Everybody wants it, there is one right answer, and only the parser knows it. `JsonError.path()` does this for JSON. So `toml` should tell the path and line of a value. Until then, a mistake says `mail.port in birds.toml`, and only a syntax error has its line. Its text is left out, since it may quote what stands there.

## Drawbacks

- A wrong mail port also stops `migrate`. In exchange, one run finds everything.
- A program that a proxy on the same machine makes public, without `public-address`, starts with insecure cookies and a made-up key. `serve` says so and `check` stops, but nobody is forced to read or run either.
- On this machine `serve` and `jobs:work` make up different keys. What one signs, the other refuses, until `BIRDS_KEY` is set.
- The compiler does not check that the closure has no effects and reads every setting.
- `Console<S>` infers the error type of a closure only if it is one expression. A longer one has to be a function with a name.

## Rationale and alternatives

- **Do nothing**, except for `APP_HTTPS`. Each program then writes 117 lines like folio's.
- **Decode a struct from TOML and lay variables over it.** It stops at the first mistake, and has no place for help, rules or `.here`.
- **Profiles**, such as `BIRDS_ENV=production`. A forgotten one silently gives the settings of development, and people add `staging`, `ci` and `demo`, each with half a copy of the rest. An address is a fact that the program needs anyway.
- **`wisp_input.Fields` as the reader.** Its names have no variable, option or help, and its errors no place. The rules are shared, and the reader is not.
- **Encrypted secrets in the repository.** One more key to keep, and conflicts that cannot be merged.
- **Read only the settings a command needs.** Then `migrate` succeeds and `serve` fails a minute later.
- **`serve` runs `migrate`.** Several servers would start it at once, and a failed one would be found with the old version already stopped.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Spring Boot** | [15 places a value can come from](https://docs.spring.io/spring-boot/reference/features/external-config.html), and files for each profile. `log-startup-info` becomes `LOGSTARTUPINFO` | Three places and one spelling. Version 2.4 [changed profiles](https://github.com/spring-projects/spring-boot/wiki/Spring-Boot-Config-Data-Migration-Guide), and somebody [lost two of three](https://github.com/spring-projects/spring-boot/issues/25712) |
| **Django** | `settings.py` is a program. [`check --deploy`](https://docs.djangoproject.com/en/6.0/ref/checks/) names risks, and `--fail-level` decides what fails. Unneeded ones go in `SILENCED_SYSTEM_CHECKS` | We take `check`. The page lists nothing about waiting migrations, for which there is [`migrate --check`](https://docs.djangoproject.com/en/6.0/ref/django-admin/). Here one command does both |
| **django-environ** | Typed values, an error for a missing one, and [`SECRET_KEY_FILE`](https://django-environ.readthedocs.io/en/latest/tips.html) | People add this to Django, so it belongs in the box |
| **Rails** | [Encrypted credentials](https://guides.rubyonrails.org/security.html) and one master key | Building assets needed the key too, so 7.1 added [`SECRET_KEY_BASE_DUMMY`](https://github.com/rails/rails/blob/v7.1.0/railties/CHANGELOG.md). Here `routes` works without any settings. Files [conflict](https://discuss.rubyonrails.org/t/editing-rails-credentials-when-theres-a-git-merge-conflict/81487) |
| **Laravel** | [`config:cache`](https://laravel.com/docs/13.x/configuration#configuration-caching) stores the settings. After that `.env` is not loaded, and `env()` outside the configuration files finds only real variables | Read once, in one place, and hand over a value. Then there is no second time and no `env()` to call |
| **Phoenix** | [`runtime.exs`](https://phoenix.hexdocs.pm/deployment.html) is read at start. Its [template](https://github.com/phoenixframework/phoenix/blob/main/installer/templates/phx_single/config/runtime.exs.eex) raises without `SECRET_KEY_BASE`, and says how to make one | The same refusal here. But `PHX_HOST` falls back to `example.com` there, which nobody notices until a link is wrong |
| **Ktor** | [`port: ${PORT:8080}`](https://ktor.io/docs/server-configuration-file.html) in the file | The file shows what may come from outside, and each name is written by hand |
| **pydantic-settings** | [A typed class](https://pydantic.dev/docs/validation/latest/concepts/pydantic_settings/), all errors at once *(from memory)*, and a folder of secrets | An unknown variable with the prefix is ignored: "A misspelled field name can therefore leave a default value in use". So `check` warns. Empty variables count as they are, unless told otherwise |
| **viper** (Go) | [Flags, environment, file, defaults](https://github.com/spf13/viper), with names as text. Empty variables count as unset | `Unmarshal` did not see variables that nothing else had named, [an issue with 7 others under it](https://github.com/spf13/viper/issues/761). A list of the names has to exist first |
| **figment and clap** (Rust) | figment [knows where each value came from](https://docs.rs/figment/latest/figment/) and says so in errors | We take that. Together, clap's defaults [beat the file and the environment](https://github.com/SergioBenitez/Figment/discussions/99). So here `cli` gets no defaults, and only options that were given count |
| **Swift Configuration** | A list of sources in the program's order, and [`isSecret: true`](https://github.com/apple/swift-configuration/blob/main/Sources/Configuration/Documentation.docc/Guides/Handling-secrets-correctly.md) at each read | The mark there protects reports, and the value is a plain `String`. A type protects it everywhere |

## Verification

- Each kind of setting: missing, empty, wrong and right, from each source and from two at once. With random sources, `read` never answers `.ok` if there was a mistake.
- No secret in any output: the text of every mistake, `settings`, `check` and `--help` is searched for it, also after a broken TOML file.
- `check` leaves an empty database empty. The starter's `main.finch` gets shorter, and folio's and roost's settings can be written with it in a test. Otherwise the design is wrong.

## Plan

1. The starter reads `APP_HTTPS` as true or false, and refuses to make up a secret when it is true. This needs nothing else.
2. `Settings`, `read` and `Site` in `wisp_cli`, with tests. Nothing uses them yet.
3. `Console<S>`, the command `settings`, and the starter.
4. `Migrator.ready` of `wisp_orm`, the command `check` and the refusals at start.
5. `isGuard`, `RouteInfo.isGuarded` and `OpenToAll` in `wisp`, and the finding for routes.
6. *Standard library:* the place of a value in `toml`. Then mistakes name the line.

## Unresolved questions

1. **Does `public-address` alone decide what a real server is?** Recommended: yes. It is needed anyway, and forgetting it is found by `check` and by a `listen` that is open to others.
2. **Does `serve` refuse to start while migrations are waiting?** Recommended: yes. Without its tables it would answer 500.
3. **Are secrets kept out of the TOML file altogether?** Recommended: yes. Then the file can be committed, and its errors can be shown.
4. **Is an empty variable a mistake?** Recommended: yes, although viper treats it as not set.
5. **Does the reader stay in `wisp_cli`, not in a crate of its own?** Recommended: yes, until a program without `wisp` wants it.
6. **Should `site` answer 400 for any host but this machine while there is no `public-address`?** Recommended: yes, with `TrustedHosts`. It finds some forgotten proxies at the first request, but not one that sends `127.0.0.1` as the host.

## Future possibilities

A command that runs when none is named, and tasks beside the server, so that folio and roost need no `serve` of their own. `birds settings --example`, which writes a TOML file with every name and its help.

## What was built

As proposed, with these differences. All six questions were built as recommended.

| | |
| --- | --- |
| `value` | Takes `standIn:` before what holds if unset. Then the compiler knows the type, and `.required` needs no annotation |
| `optional` | Also for a single setting: `s.optional("announce") { s.text("announce", .required) }`. It looks only at names that are settings. Kubernetes makes `BIRDS_MAIL_SERVICE_HOST` for a service `birds-mail`, and that must not turn mail on |
| `trusted-proxies` | A list, so an array in the file. An option for a list may have commas too |
| `check` between settings | Takes a `wisp_input.Problem`, and `with:` as [RFC 0003](0003-validation.md) has it |
| `Site.layers(on:)` | New. Adds `TrustedProxies`, and without a `public-address` a layer that answers any host but this machine with 400. That also stops pages elsewhere whose name leads here |
| `Console.usually("serve")` | New, for a program that serves when no command is named. Folio did this by hand |
| `site` and `routes` | `site` takes a `Program`, since RFC 0014 made that. `routes` takes a `Kernel`, so that `check` sees the global layers |
| `settings --help` | Lists every setting with its variable, option and help. Other commands name it |
| `Migrator.ready` | Not added. `status` no longer writes, and `check` words what waits itself. The rest of `wisp_orm` 0003 is still undecided |
| Two mistakes of a program | A name that is read only sometimes, and two names with one variable, are reported at each start |
| Starter | HSTS for a day over HTTPS, since browsers remember it |
| Folio and roost | Both use it. Folio's 117 lines for mail are 55, and it no longer has options of its own but `--renamed`. The file has `public-address` and `[mail]` now. Roost listens on port 8080 unless told otherwise. `check` found its two routes that are open on purpose |
| Not built | The line of a mistake in the file, which needs `toml` |

- **`check` makes the program** to see its routes, so making it must not take a port or start work. Roost has a `serve` of its own for that reason. SQLite makes an empty file when it is opened.
- **Tests:** each kind of setting from each source, 3,000 random mixtures in which nothing wrong and no secret gets out, `check` on an empty database that stays empty, and a new project made by `wisp new`.

## What was checked

- **Run:** `APP_HTTPS=false`, the answers of `toml.decode`, `--https=false` refused by `cli`, and `Migrator.status` creating its table. A prototype of about 580 lines, used from a second module: `text`, `int`, `flag`, `list`, `value`, `secret`, `key`, `optional`, the three sources, both runs of the closure, `Console<S>` with `serve`, `routes`, `migrate`, `jobs:work`, `settings`, `check` and `command`, and the refusals of a start for an open `listen`, waiting migrations and a short key. Once migrated, `serve` started and stopped on a signal. The signatures compile, with any printable error and without `Send` for `S`. The list of mistakes above is its output, shortened. The other output blocks are tidied: it prints levels as `Level.stop`.
- **Not tried:** `Settings.check`, `jobs` with settings, `starting:`, `isGuard` (the prototype compared names), two names for one variable, warnings for unknown variables, `--help`, `Migrator.waiting`, and folio's or roost's settings.
- **Read:** the linked pages and sources, some only in part. The page on conflicts in credentials comes from the [comparison](../../../docs/comparison/work.md), where it was read as a search result.

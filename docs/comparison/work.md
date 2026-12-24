# Jobs, mail, commands, tests and running a program, compared with seven frameworks

24 December 2026, Wisps commit 90d5b11, Finch 2704fca6. Our source and the frameworks' documentation were read. Nothing was built or run.

Versions of the documentation read: Django 6.0, Laravel 13.x, Rails 8.1, Spring Boot 4.2, Ktor 3.6, Phoenix 1.8, Drush 13. Star counts and comment counts are from GitHub on that day.

## Pushing and doing jobs

**What it does today.** All kinds of work are one enum. [`JobQueue.push`](../../crates/wisp_queue/src/queue.finch) writes a row, inside the caller's transaction if there is one. [`run`](../../crates/wisp_queue/src/work.finch) does the jobs with several workers. A lease says who has a job, and another server takes over when it lapses. A failed job is tried five times, with longer and longer pauses.

**How its users use it.** Two programs.

- Folio: one enum of six chores (`apps/folio/src/storage/chores.finch:13`), pushed at `:31` and, with a fact in one transaction, at `:38`. The performer is `apps/folio/src/mail/caretaker.finch:83`.
- The starter: three kinds of work (`crates/wisp_cli/starter/src/work.finch:8-12`).
- Roost has no queue. It wrote a loop of its own, see *Timetable*.

**Their workarounds.**

- **Turning an error into a `Setback`.** The starter writes this three times in one function (`work.finch:33, 39, 44`):

  ```
  .mapError { e in wisp_queue.Setback.again(f"{e}") }?
  ```

  Folio wrote three helpers for the same purpose, `kept`, `written` and `setback` (`caretaker.finch:66-81`), and still has the long form once at `:120`. Handlers have `orAbort()` for this. Performers have nothing.
- **A silent log.** Folio's tests define `Quiet`, a `JobLog` that says nothing (`apps/folio/src/scenarios/chores_tests.finch:28-33`).
- **No pause in tests.** The same tests set the queue up again with `trying(times: 8, firstPauseMs: 0)` (`:42`). The 8 is a copy of the one in `chores.finch:22`.

Two weaknesses that no user has hit yet, found by reading:

- **A job that hangs keeps its worker for ever.** `keep` renews the lease until `perform` returns (`work.finch:203-218`), and nothing limits that. Four such jobs stop a default `Shift`.
- **A job that an older program cannot read is given up at once** (`work.finch:175`). While a new version is rolled out, an old server can take a job of a new kind and give it up. The README says so and offers `revive`, but nobody is told to run it.

**The same thing in the seven.**

| Framework | How it looks | Better or worse than ours |
| --- | --- | --- |
| Laravel | `ProcessPodcast::dispatch($podcast)` | Time limit of 60 seconds, unique and debounced jobs, chains, batches, limits per key. [Docs](https://laravel.com/docs/13.x/queues) |
| Rails | `GuestsCleanupJob.perform_later guest` | Solid Queue adds priorities and `limits_concurrency`. Jobs of a dead process are marked failed. [Solid Queue](https://github.com/rails/solid_queue) |
| Phoenix (Oban) | `Oban.insert(Worker.new(%{id: 1}))` | Has `timeout/1`, snooze, cancelling. No limit by default either. [Oban.Worker](https://oban.hexdocs.pm/Oban.Worker.html) |
| Django | `email_users.enqueue(...)` | A standard interface, but no worker is included. [Tasks](https://docs.djangoproject.com/en/6.0/topics/tasks/) |
| Drupal | Queue API, `drush queue:run` | Not looked up in detail |
| Spring Boot | `@Async`, `@Scheduled` | Runs in memory. For lasting jobs people add a library |
| Ktor | – | Not looked up |

**What THEIR users work around.**

- **Jobs done twice.** Celery with Redis hands a job out again when it takes longer than the [visibility timeout](https://docs.celeryq.dev/en/stable/getting-started/backends-and-brokers/redis.html), an hour by default. [Long tasks are executed multiple times](https://github.com/celery/celery/issues/3430) is open since 2016. Our lease is renewed, so a long job does not cause this.
- **Jobs that start before the data is saved.** This is second in a [well-known list of Celery mistakes](https://adamj.eu/tech/2020/02/03/common-celery-issues-on-django-projects/). The advice is `transaction.on_commit`. We do not have the problem, since the job is part of the transaction.
- **Changing what a job holds while old ones wait.** The same list says to treat it like a database migration. This is the second weakness above.
- **Jobs left behind by dead workers.** [How to recover in-process yet abandoned jobs?](https://github.com/rails/solid_queue/issues/159) has 43 comments. Our lease covers it.
- **Workers that stop without a word.** [Solid Queue 585](https://github.com/rails/solid_queue/issues/585). One cause can be a job that never ends, though that report does not name its cause.
- **Workers that grow.** [Continuous memory leak](https://github.com/celery/celery/issues/4843) in Celery has 178 comments, and Solid Queue is asked to [restart its workers](https://github.com/rails/solid_queue/issues/262) from time to time.
- **What costs money.** [Oban Pro](https://oban.pro/docs/pro/overview.html) sells batches, chains, workflows, rate limits and limits across servers. [sidekiq-unique-jobs](https://github.com/mhenrixon/sidekiq-unique-jobs) exists because unique jobs are part of [Sidekiq Enterprise](https://github.com/sidekiq/sidekiq/issues/4164). We have `once`.

**Verdict.** Improve in wisp, S to M. The base is sound, and it avoids the three complaints heard most. Proposed RFC: **Jobs that hang, wait or cannot be read**. It must solve:

- A time limit for each attempt, on by default and set on `Shift`. Reaching it is an ordinary failure, as in Oban. `tasks.withTimeout` exists. A native call can overrun it, and that must be said.
- A job this program cannot read goes back for a while, so that a newer server can take it, and is given up only later.
- Taking back a job that waits.
- Whether priorities and limits per key are wanted. No user here needs them, so my guess is no. A second queue serves as priority today.
- Not batches or chains: a job can push the next one in its own transaction.

Without an RFC: `orAgain()`, a silent `JobLog`, and `drain` that ignores pauses.

## Timetable

**What it does today.** [`Timetable`](../../crates/wisp_queue/src/timetable.finch) queues a job every so many minutes, hourly, daily or weekly, in UTC. Every server may run it, and only the first queues the job. A moment missed while nothing ran is made up for once.

**How its users use it.** Folio has one entry, at 3:30 (`caretaker.finch:31`). The starter has two (`work.finch:18-19`).

**Their workarounds.** Roost does without and counts seconds, nine lines in `apps/roost/src/main.finch:71-79`:

```
if seconds % 3600 == 0 { _ = sessions.sweep() }
```

It drops the error, and each server would do it. The reason is probably that a timetable needs a queue, a performer and a migration, which is much for one small chore. That is a guess.

The queue reads the system's clock directly (`queue.finch:178`), so its tests sleep, five times in `queue_tests.finch`. `tick(at:)` exists but is private. Ten other types have `withClock`.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Laravel | `Schedule::job(new Heartbeat)->dailyAt('13:00')->timezone('America/Chicago')` | Readable, with time zones. One server only if you add `onOneServer`. [Docs](https://laravel.com/docs/13.x/scheduling) |
| Rails | `schedule: every day at 9am` in `recurring.yml` | A mistake shows only when the worker starts. [Solid Queue](https://github.com/rails/solid_queue) |
| Phoenix (Oban) | `{"0 * * * *", MyApp.HourlyWorker}` | Zones for all or for each entry. [Docs](https://oban.hexdocs.pm/periodic_jobs.html) |
| Spring Boot | `@Scheduled(cron = "...")` | Runs on every server |
| Django | – | Not included |
| Drupal | `hook_cron` | Not looked up in detail |
| Ktor | – | Not looked up |

**What THEIR users work around.**

- **Once per server instead of once.** [ShedLock](https://github.com/lukas-krecan/ShedLock) (4,200 stars) exists only for that in Spring. We have it built in.
- **Nobody notices that a task stopped running.** Spatie's [schedule monitor](https://github.com/spatie/laravel-schedule-monitor) logs each start, end and failure. We cannot answer "when did `tidy` last run?" either, though the moment is in `wisp_beats`.
- **Summer time.** Laravel [warns](https://laravel.com/docs/13.x/scheduling#timezones) that a task may run twice or not at all, and advises against zones. Oban had a [mistake of one hour](https://github.com/oban-bg/oban/issues/1525) in October 2026.
- **Typing mistakes in cron lines that stop the worker.** Solid Queue users want to [check them before deploying](https://github.com/rails/solid_queue/issues/780). `Every` is checked by the compiler, except for its numbers.
- **Schedules changed while running.** [django-celery-beat](https://github.com/celery/django-celery-beat) keeps them in the database, and Oban Pro sells it.

**Verdict.** Improve in wisp, S to M. Keep `Every` and do not add cron strings. Proposed RFC: **A timetable in local time**. It must solve:

- A zone for daily and weekly moments. `datetime.TimeZone.iana` and `resolveLocal` exist.
- What happens to 2:30 on the days when clocks change: once, never twice, never left out.
- Refusing impossible numbers, such as hour 25, which `daily` accepts today.
- `withClock` for the queue and the timetable.
- Showing when each entry last ran and will run next.

## Looking after jobs

**What it does today.** [`Console.jobs`](../../crates/wisp_cli/src/builtins.finch) adds `jobs`, `jobs:retry` and `jobs:forget`. `jobs` prints how many wait, how many were given up, and the last 20 of those. In code there are `tally`, `failures`, `revive` and `forget`.

**How its users use it.** Folio adds the three commands (`apps/folio/src/commands.finch:21-25`), uses `tally` to refuse letters above 1,000 (`chores.finch:43`), and calls `forget` once a day (`caretaker.finch:119`). The starter adds the commands (`main.finch:18`).

**Their workarounds.**

- Folio turns job events into log lines with levels, 19 lines (`caretaker.finch:91-110`). `ConsoleJobLog` only prints.
- Nothing reaches `/metrics`. `observe.Metrics` counts requests and takes no numbers of others. Folio's `/metrics` is made by the cluster (`apps/folio/src/serving.finch`, `nodeKernel`), and has nothing about jobs.
- `jobs:retry` needs each number typed out. After a mail server was away, that can be hundreds.
- `tally` does not say how long the oldest job has waited, which is the number that shows trouble.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Laravel | Horizon, a page at `/horizon` | Waiting times, throughput, tags, alarms for long waits. Redis only. [Docs](https://laravel.com/docs/13.x/horizon) |
| Rails | [Mission Control](https://github.com/rails/mission_control-jobs) | A page to look at, retry and discard. A separate package, closed by default |
| Phoenix | [Oban Web](https://github.com/oban-bg/oban_web); [LiveDashboard](https://phoenix-live-dashboard.hexdocs.pm/Phoenix.LiveDashboard.html) for the system | LiveDashboard is added for development, and its guide asks for sign-in before it in production |
| Spring Boot | Actuator, `/actuator/scheduledtasks` | JSON. Only `health` is open by default. [Docs](https://docs.spring.io/spring-boot/reference/actuator/endpoints.html) |
| Drupal | `drush queue:list`, `queue:run`, `queue:delete` | Commands like ours. [Drush](https://www.drush.org/13.x/commands/all/) |
| Django | – | None in the tasks framework |
| Ktor | – | Not looked up |

**What THEIR users work around.**

- **Nobody hears of a failed job.** Spatie's [failed job monitor](https://github.com/spatie/laravel-failed-job-monitor) sends a mail or a message to Slack.
- **No page for the queue.** [Flower](https://github.com/mher/flower) (7,200 stars) for Celery, [Spring Boot Admin](https://github.com/codecentric/spring-boot-admin) (12,900) for Actuator.
- **Pages for operators that were left open.** Actuator's heap dump and environment pages gave away passwords, as [Wiz](https://www.wiz.io/blog/spring-boot-actuator-misconfigurations) describes. Spring now hides values and opens only `health`. Mission Control was asked this week to [limit guesses at its password](https://github.com/rails/mission_control-jobs/issues/371).

**Verdict.** Improve in wisp, S. No page: numbers for the monitoring that people have, and better commands. Proposed for the RFC **Jobs that hang, wait or cannot be read**:

- The age of the oldest job that is due, in `tally` and in `jobs`.
- `jobs:retry --all`, and a list of what waits.
- A way to add numbers to `observe.Metrics`, so that the queue and others can. This touches `wisp`, so it may deserve its own short text.

A `JobLog` that writes to a `log.Logger` needs no RFC.

## Messages and letters

**What it does today.** [`Message`](../../crates/wisp_mail/src/message.finch) has a sender, recipients, a subject, text and perhaps HTML. It cannot get headers by hand, so a stranger's text cannot add recipients. `stamped()` keeps one id for several attempts. There is no Cc, no attachment, and no `README.md` for the package.

**How its users use it.** Folio only: five letters (`apps/folio/src/mail/post.finch:42-90`). The starter and roost send nothing.

**Their workarounds.** Folio built a small letter language, so that text and HTML never differ. The type takes 20 lines (`post.finch:93-112`), and joining the parts nine (`:32-40`):

```
enum LetterPart {
    case words(String)
    case action(String, String)
}
```

`plain()` gives the text and `shown()` the HTML. The HTML has one inline style and no layout. `quotable` and `unlinked` (`:114-132`) keep strangers' words from turning into links in mail programs. Any program that names users in letters needs that.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Laravel | `(new MailMessage)->line('...')->action('View Invoice', $url)` | Folio's idea, with a theme. Markdown letters make HTML and text from one source. [Mail](https://laravel.com/docs/13.x/mail) |
| Rails | `mail(to: ..., subject: ...)` with two templates | Layouts, `attachments.inline`. Two sources that can differ. [Guide](https://guides.rubyonrails.org/action_mailer_basics.html) |
| Django | `EmailMultiAlternatives`, `attach_alternative` | Two sources by hand, with attachments. [Docs](https://docs.djangoproject.com/en/6.0/topics/email/) |
| Phoenix (Swoosh) | `new() \|> to(...) \|> html_body(...)` | Not looked up in detail |
| Spring Boot, Drupal, Ktor | – | Not looked up |

**What THEIR users work around.**

- **Mail programs ignore style sheets.** [premailer](https://github.com/premailer/premailer) moves styles into each element, and [premailer-rails](https://github.com/fphilipe/premailer-rails) does so for every letter. It also makes the text from the HTML.
- **HTML for mail is hard to write.** [MJML](https://github.com/mjmlio/mjml) (18,300 stars) is a language of its own for it.

Both show that free HTML in mail does not work well. A few fixed parts, styled once by the library, avoid it.

**Verdict.** Add in `wisp_mail`, M. Proposed RFC: **Letters written once**. It must solve:

- A value of a few parts (words, action, perhaps list and picture) that gives both forms. `Letter` is already the name of a trait.
- One look, with styles in each element and a place for a name or logo.
- Attachments, and pictures inside the letter: `multipart/mixed` around `alternative`, as in Rails.
- What to do with strangers' words. Folio's `quotable` is the example.
- Whether translation has a place. The rest of `wisp` has none, so probably not yet.

## Sending mail and seeing it in development

**What it does today.** A [`Mailer`](../../crates/wisp_mail/src/mailer.finch) sends. `SmtpMailer` is the real one, `FolderMailer` writes `.eml` files, `MemoryMailer` is for tests. There is also [`MailQueue`](../../crates/wisp_mail/src/queue.finch), a queue in memory.

**How its users use it.** Folio uses SMTP or a folder (`mail_settings.finch:79, 82`), and `MemoryMailer` in tests (`account_tests.finch:27`) and to fill a gap in `lib.finch:60`.

**Nobody uses `MailQueue`.** Folio sends letters as jobs of `wisp_queue`, which outlive a restart. So there are two queues, with two logs, two kinds of retry and two sets of names.

**Their workarounds.**

- A mailer that fails on purpose, `Flaky` (`chores_tests.finch:16-26`).
- Finding a letter and the link in it: `letter(to:count:)` waits up to five seconds for it (`account_tests.finch:42-49`), and `tokenIn` cuts the token out (`:76-79`).
- In development the letter is a file that has to be found and opened by hand.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Rails | `/rails/mailers/user_mailer/welcome_email` | Shows a letter with made-up data, without sending it |
| Phoenix | `forward "/mailbox", Plug.Swoosh.MailboxPreview` | Shows what was really sent. [Docs](https://swoosh.hexdocs.pm/Plug.Swoosh.MailboxPreview.html) |
| Laravel | Return the letter from a route | Nothing new to learn |
| Django | Console and file backends, `mail.outbox` in tests | Like our folder and memory |
| Spring Boot, Ktor, Drupal | – | Not looked up |

**What THEIR users work around.**

- **Seeing mail.** [letter_opener](https://github.com/ryanb/letter_opener) opens each letter in the browser, and [letter_opener_web](https://github.com/fgrehm/letter_opener_web) is a page for them. [Mailpit](https://github.com/axllent/mailpit) (11,300 stars) is a mail server for development, for any language. It works with `SmtpMailer` only if that can speak without TLS, and we offer `implicitTls` and `startTls` only.
- **Providers.** [Anymail](https://github.com/anymail/django-anymail) adds their APIs to Django, with bounces and complaints as signals.
- **Tests that fail now and then.** Swoosh hands letters to the test as messages, and [several checks in one test](https://github.com/swoosh/swoosh/issues/488) sometimes fail. A list to look at, as in `MemoryMailer`, is simpler.

**Verdict.** Improve in `wisp_mail`, S to M, in the same RFC, **Letters written once**:

- A page that shows the letters of a `FolderMailer`. It holds links that work, so it needs a safe default: only for this machine, and never added unasked.
- Whether `MailQueue` goes. I would remove it and point to `wisp_queue`.
- `MemoryMailer` that can be told to fail, and `latest(to:)`.

Leave out: APIs of providers (all take SMTP, and `Mailer` is one method), DKIM (the provider signs), bounces (each provider differs).

## Console, commands and `wisp new`

**What it does today.** [`Console`](../../crates/wisp_cli/src/console.finch) collects commands. `site`, `database`, `jobs` and `worker` add the usual ones. [`wisp new`](../../crates/wisp_cli/src/starting.finch) copies the starter, a tested program, under a new name.

**How its users use it.**

- The starter uses all four (`crates/wisp_cli/starter/src/main.finch:11-24`).
- Folio uses `routes`, `jobs` and `command` (`commands.finch:18-26`, `main.finch:18-21`).
- Roost does not use it. It has a `cli.Command` with seven options and handles `--help` itself.

**Their workarounds.**

- **Only `jobs` accepts options.** `site` takes a closure without arguments (`builtins.finch:13`), and so do `database` (`:37`) and `worker` (`:129`). A program that asks `--database` cannot use them. Folio has its own `serve` for that reason, 12 options and about 50 lines (`main.finch:29-80`).
- **A command that runs by default.** Folio looks at the first argument itself (`main.finch:14-17`):

  ```
  let serves = first.hasPrefix("-") && first != "--help" && first != "-h"
  ```

- **Turning errors into `Failure`.** The starter does it three times (`main.finch:13, 15, 21`) and folio three (`commands.finch:30, 33, 39`). `Console` has `orFail()` for this, but keeps it to itself (`builtins.finch:161`).
- **`routes` needs a whole program.** Folio opens a database in memory and builds everything just to list them (`commands.finch:29-34`).

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Laravel | `php artisan make:command` | Commands found by themselves, with many built in |
| Django | A file in `management/commands` | `BaseCommand` with `add_arguments`. Found by its place. [Docs](https://docs.djangoproject.com/en/6.0/howto/custom-management-commands/) |
| Rails | `bin/rails` | Generators, consoles, credentials. [Guide](https://guides.rubyonrails.org/command_line.html) |
| Phoenix | `mix phx.routes`, `mix phx.gen.html` | Tasks of the build tool, which are missing in a release |
| Drupal | Drush | Itself an addition that everybody installs |
| Spring Boot, Ktor | – | A program that serves. Commands not looked up |

**What THEIR users work around.** [django-extensions](https://django-extensions.readthedocs.io/en/latest/command_extensions.html) (6,800 stars) adds `show_urls`, `shell_plus`, `runserver_plus` and `reset_db`. We have the first. Phoenix projects write a [`Release` module](https://phoenix.hexdocs.pm/releases.html) to run migrations, since `mix` is not there in production. Our commands are in the program itself, so `migrate` always works.

**Verdict.** Improve in `wisp_cli`, S. The shape is right. The options belong to the RFC on settings, since both ask where a program learns its database and address. Without an RFC: public `orFail()`, and a default command.

## Settings and secrets

**What it does today.** Nothing. `process.envVar` and `toml.decode` are in the standard library, and each program does the rest.

**How its users use it.** Folio: 12 options, a TOML file, eight environment variables. Roost: seven options. The starter: two environment variables.

**Their workarounds.**

- **Folio names every mail setting three times**: in a comment, as a field, and when the environment overrides it. `apps/folio/src/mail/mail_settings.finch` has 117 lines, all by hand:

  ```
  host: environment["FOLIO_MAIL_HOST"] ?? self.host,
  ```

  It has good ideas that others will miss. The type has no `Debug`, so a password cannot be logged (`:19`), and errors of the TOML parser are hidden because they may quote it (`:43-50`). It reports only the first mistake.
- **`proxies(_:)` is there twice**, in `apps/folio/src/main.finch` and `apps/roost/src/main.finch`.
- **A mistake in the starter, so in every new program:** `APP_HTTPS=false` turns HTTPS on, since only the presence is tested (`main.finch:14`):

  ```
  overHttps: process.envVar("APP_HTTPS").isSome
  ```

- Without `APP_SECRET` the starter prints a line and makes one up (`:29-33`). With several servers, forms then fail at random.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Spring Boot | `@ConfigurationProperties("my.service") record ...` | Typed, checked at start, can read a folder of secret files. 11 places a value can come from. [Docs](https://docs.spring.io/spring-boot/reference/features/external-config.html) |
| Ktor | `port: "$PORT:8080"` in YAML | The file shows what comes from outside. Read as text. [Docs](https://ktor.io/docs/server-configuration-file.html) |
| Rails | `Rails.application.credentials.api_key` | Secrets encrypted in the repository, one key to unlock them. [Guide](https://guides.rubyonrails.org/security.html#custom-credentials) |
| Laravel | `config('app.name')`, `.env` | Names are strings. `env:encrypt` for the file. [Docs](https://laravel.com/docs/13.x/configuration) |
| Django | `settings.py` | A program, so anything goes |
| Phoenix | `config/runtime.exs` | Read at start |
| Drupal | `drush config:export` | Settings changed on the site and saved as files |

**What THEIR users work around.**

- **No types and no `.env` in Django.** [django-environ](https://django-environ.readthedocs.io/en/latest/quickstart.html) (3,200 stars) reads typed values and fails if one is missing.
- **A `.env` file.** [dotenv](https://github.com/bkeepers/dotenv) in Ruby, [python-dotenv](https://github.com/theskumar/python-dotenv) (8,900 stars) in Python. Spring has been [asked for it since 2020](https://github.com/spring-projects/spring-boot/issues/24229). The authors of dotenv made it for development and say there are better ways in production.
- **Two times at which settings are read.** In Laravel, [`env()` finds nothing in `.env`](https://laravel.com/docs/13.x/configuration#configuration-caching) outside the configuration files once they are cached. In Elixir, `config.exs` is read when building a release, so it gets the [values of the build machine](https://elixirforum.com/t/config-exs-and-system-get-env-2-are-values-actually-read-at-runtime/56481).
- **Profiles.** Spring changed how they work in 2.4 and needed a [migration guide](https://github.com/spring-projects/spring-boot/wiki/Spring-Boot-Config-Data-Migration-Guide). [People found](https://github.com/spring-projects/spring-boot/issues/25712) that other profiles were active than before.
- **Encrypted files in the repository.** They [cannot be merged](https://discuss.rubyonrails.org/t/editing-rails-credentials-when-theres-a-git-merge-conflict/81487), and [changing the key](https://discuss.rubyonrails.org/t/key-rotation-story-for-credentials/73118) is laborious. There are packages just for the conflicts.
- **Settings that belong to one place only.** Drupal sites add [config_split](https://www.drupal.org/project/config_split) and [config_ignore](https://www.drupal.org/project/config_ignore).

**Verdict.** Add in wisp, M. Proposed RFC: **Settings, read once and checked**. It must solve:

- One closure that builds the program's own struct, as `req.read` does. `wisp_input` may already be most of it.
- Three places only: a file, then the environment, then options. No profiles.
- Every mistake at once, each with the name of the variable or line to change, and never with the value of a secret.
- A type for secrets that cannot be printed, read from a variable or a file. No encrypted files.
- The same value given to `site`, `database`, `jobs` and `worker`, so that folio's `serve` could be an ordinary one.
- A `check` command, see *Going live*.

## Testing a wisp program

**What it does today.** `kernel.handle(request)` answers without a network. SQLite in memory gives each test a database. `queue.drain` does the jobs, `MemoryMailer` keeps the letters. The standard library has `FixedClock` and `MockHttpTransport`. There is no help for anything a browser does.

**How its users use it.** Eight files: `apps/roost/src/app_tests.finch`, and seven in `apps/folio/src/scenarios`. The starter has one, `app_tests.finch`. Folio's tests make a visitor or stranger on about 65 lines, and roost's call `ask` on 19.

**Their workarounds.** All three wrote a browser.

| Where | What | Lines |
| --- | --- | --- |
| `apps/folio/src/scenarios/api_tests.finch:11-41` | `Browser` with `send`, `get`, `post`, `put`, and `visitor` to sign up | 31 |
| `apps/roost/src/app_tests.finch:14-50` | `Visitor` with `ask`, `keeping`, and `somebody` to sign up | about 35 |
| `crates/wisp_cli/starter/src/app_tests.finch:12-21` | `send`, which opens the page, then sends its form | 10 |

- **The cookie is cut out by hand** in all three, and again in `account_attack_tests.finch:9` and `account_tests.finch:176, 181`.
- **A mistake:** `account_tests.finch:167` forgets to cut, and sends `HttpOnly` and the rest back as cookies. The test passes all the same.
- **None of them keeps cookies.** Whoever signs in again has to build a new `Browser` by hand, which is why the line above exists.
- **The token of a form is found by splitting HTML** (starter, `:16-18`):

  ```
  .split(separator: "name=\"_csrf\" value=\"")[1]
  .split(separator: "\"")[0]
  ```

  A new user reads this in the first test of the first project.
- **JSON is split as text.** Roost, `codeOf` (`:92-97`): `list.split(separator: "\"code\":\"")[1]`. If the field is missing, the test traps and does not say why.
- Folio repeats `guard let kernel = site() else { #expect(false); return }`.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `self.client.force_login(user)`, `get(url, follow=True)` | Keeps cookies. Turns CSRF checks off unless asked. Does not read forms. [Docs](https://docs.djangoproject.com/en/6.0/topics/testing/tools/) |
| Laravel | `$this->actingAs($user)->get('/')->assertOk()` | Many checks for JSON and pages. [Docs](https://laravel.com/docs/13.x/http-tests) |
| Rails | `follow_redirect!`, `assert_enqueued_email_with` | Redirects one at a time. System tests use a real browser. [Guide](https://guides.rubyonrails.org/testing.html) |
| Phoenix | `conn \|> get("/") \|> html_response(200)` | Cookies go on to the next request. [ConnTest](https://phoenix.hexdocs.pm/Phoenix.ConnTest.html) |
| Ktor | `testApplication { client.get("/") }` | The usual HTTP client, without a server. [Docs](https://ktor.io/docs/server-testing.html) |
| Spring Boot | `@ServiceConnection` with Testcontainers | A real database in a container, connected by itself. [Docs](https://docs.spring.io/spring-boot/reference/testing/testcontainers.html) |
| Drupal | – | Not looked up |

**What THEIR users work around.**

- **Filling in the form that is on the page.** [PhoenixTest](https://phoenix-test.hexdocs.pm/PhoenixTest.html) is a package for that: `fill_in`, then `click_button`, which sends hidden fields too. [Capybara](https://github.com/teamcapybara/capybara) (10,200 stars) does it for Ruby.
- **Tests in a real browser are slow and fail at random.** The author of Rails wrote that [system tests have failed](https://world.hey.com/dhh/system-tests-have-failed-d90af718). This speaks for a client that knows pages without a browser.
- **Test data.** [factory_boy](https://github.com/FactoryBoy/factory_boy) (3,800 stars), [factory_bot](https://github.com/thoughtbot/factory_bot_rails), [ex_machina](https://github.com/beam-community/ex_machina). They fill in what a test does not care about. In Finch, a function that returns a struct with `copy` does that.
- **Stopping the clock.** [freezegun](https://github.com/spulec/freezegun), [time-machine](https://github.com/adamchainz/time-machine), [timecop](https://github.com/travisjeffery/timecop) replace the clock of the whole process. Handing over a `Clock` is better, and only the queue lacks it.
- **Tests that share a database.** [pytest-django](https://pytest-django.readthedocs.io/en/latest/database.html) wraps each in a transaction, and has a second mode for code that uses transactions. SQLite in memory avoids both.

**Verdict.** Add in wisp, M. This is the clearest gap: three users, three copies, one mistake. Proposed RFC: **A browser for tests** (`wisp.testing`). It must solve:

- Keeping cookies between requests, with their path, end and `Secure`.
- Sending the form that a page shows, with its hidden fields. Checks against CSRF stay on. This needs a small reader of HTML, and the standard library has none.
- Following a redirect when asked, never silently.
- `reply.json<T>()` and page checks that say what was there when they fail.
- Signing in without the form, only through something the program hands over, so that no back door exists.
- The starter must use it.

## Developing

**What it does today.** `finch run` builds and starts. `finch check` is the fast loop. Nothing restarts the program when a file changes.

**How its users use it.** Folio and roost have a `build.sh` for the client, and the server reads its files at the start, so a change needs both by hand. `apps/folio/cluster.sh` starts three servers.

**Their workarounds.** None written down. The habit is to stop and start.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Phoenix | `mix phx.server` | Compiles changed modules at the next request |
| Rails | `bin/rails server`, `bin/rails console` | Loads changed files again. A console with everything loaded |
| Laravel | `artisan tinker`, `artisan pail` | [Tinker](https://laravel.com/docs/13.x/artisan#tinker) is a console. [Pail](https://laravel.com/docs/13.x/logging#tailing-log-messages-using-pail) shows the log live, with filters. [Telescope](https://laravel.com/docs/13.x/telescope) keeps each request, query and letter |
| Django | `runserver`, `shell` | Restarts on a change |
| Spring Boot | devtools | Restarts with a second class loader. [Docs](https://docs.spring.io/spring-boot/reference/using/devtools.html) |
| Ktor | Development mode with `watch` | Needs a second program that compiles. [Docs](https://ktor.io/docs/server-auto-reload.html) |
| Drupal | – | Not looked up |

**What THEIR users work around.**

- **Loading code into a running program breaks.** Spring's devtools give a [`ClassCastException`](https://github.com/spring-projects/spring-boot/issues/15127) where two loaders meet, and there are several such reports. Ktor has had [Autoreload is broken](https://github.com/ktorio/ktor/issues/753) and [a crash if a request comes too soon](https://github.com/ktorio/ktor/issues/4717).
- **Seeing the queries of a page.** [Laravel Debugbar](https://github.com/fruitcake/laravel-debugbar) (19,300 stars) and [Django Debug Toolbar](https://github.com/django-commons/django-debug-toolbar). For us this belongs to the comparison of the ORM and logging.
- **Help for editors.** [laravel-ide-helper](https://github.com/barryvdh/laravel-ide-helper) (15,000 stars) exists because the editor cannot see what the framework does by magic. Our code has none of that.
- **General tools.** [watchexec](https://github.com/watchexec/watchexec) runs any command when files change.

**Verdict.** Leave most of it.

- **Restarting:** belongs in Finch, as `finch run --watch`, S to M, since `finch` knows which files a program is made of. `watch` in the standard library works on macOS and Linux. Build, then replace the process. Until then, name `watchexec` in the README. No RFC for wisp.
- **Generators:** leave. Phoenix writes [a whole set of files for one table](https://phoenix.hexdocs.pm/Mix.Tasks.Phx.Gen.Html.html), which then belong to the program. If so much is needed, the API is too long.
- **Console:** leave. Finch is compiled. A test or a `command` does it.

## Going live

**What it does today.** `finch build --release --target linux-x64` makes one program. Finch's guide (*Getting started*) says that its published Linux tools need glibc 2.39. Which version a program built with them needs, it does not say. `migrate` is a command of the program. `Health` gives `/livez` and `/readyz`. No text says how to put a program on a server, and there is no Dockerfile.

**How its users use it.** Folio and roost run from a checkout. `CLAUDE.md` describes proxies and secrets for both.

**Their workarounds.**

- **The framework has to be on the same disk.** `wisp new` writes the full path of the checkout into `finch.toml` (`starting.finch:38-42`). Finch does not have packages from elsewhere yet, as its guide says in *Modules and workspaces*. So a build in a container or CI has to bring a second repository and change the paths.
- **Files beside the program.** The starter opens `public` in the current folder (`main.finch:14`), folio has `--assets`, roost `--files`. The program alone is not enough. I found no way in Finch to put files into it.
- **Nothing notices missing migrations.** `serve` does not run them, and does not say so.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Rails | A Dockerfile in every new program | Works on the first day |
| Phoenix | `mix phx.gen.release --docker` | Writes the scripts `server` and `migrate`. [Guide](https://phoenix.hexdocs.pm/releases.html) |
| Django | `manage.py check --deploy` | Names each risk, with a number and a hint. [Checks](https://docs.djangoproject.com/en/6.0/ref/checks/) |
| Spring Boot | A jar with everything, layers for Docker | [Docs](https://docs.spring.io/spring-boot/reference/packaging/container-images/dockerfiles.html) |
| Laravel | `artisan optimize`, a list of steps | [Docs](https://laravel.com/docs/13.x/deployment) |
| Drupal | `drush config:import` | Settings travel as files |
| Ktor | – | Not looked up |

**What THEIR users work around.** [Kamal](https://github.com/basecamp/kamal) (14,800 stars) came from Rails to put containers on servers, and is not tied to it. [laravel-backup](https://github.com/spatie/laravel-backup) (6,000) is installed for backups. Horizon and other Laravel workers need [Supervisor](https://laravel.com/docs/13.x/horizon#deploying-horizon) and must be restarted at each release. A Django project has a checklist to follow, and `check --deploy` covers only part of it.

**Verdict.**

- **`check`, S, in wisp:** in the RFC **Settings, read once and checked**. Missing migrations, a secret that is missing or too short, HTTPS off, no public address for mail. Each with a name and what to do. Programs can add their own.
- **A page on going live with a Dockerfile, S, in wisp:** no RFC. It has to be tried on a real machine first.
- **Finch, M to L:** packages from a git address. Proposed RFC for Finch: **Packages from elsewhere**. Nobody can use wisp without a checkout until then.
- **Finch, S to M:** files as constants of the program. Proposed RFC for Finch: **Files inside a program**. It must say how large they may be and how development still reads them from the disk.

## Admin pages and API descriptions

**What it does today.** Neither exists. [RFC 0003](../../crates/wisp/rfcs/0003-validation.md) mentions a description of the fields as a later step.

**How its users use it.** Folio and roost have JSON APIs for their own Elm clients, with types written on both sides. `CLAUDE.md` says to change `messages.finch` and `Protocol.elm` together. Neither has pages for an administrator.

**Their workarounds.** None for administration. For the API, two sets of types kept equal by hand, and tests.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `admin.site.register(Author)` | A whole site from one line. Its docs limit it to [an organization's internal tool](https://docs.djangoproject.com/en/6.0/ref/contrib/admin/) |
| Drupal | The site is its own admin | Not comparable |
| Ktor | A compiler plugin reads the routes | OpenAPI. [Docs](https://ktor.io/docs/openapi-spec-generation.html) |
| Laravel, Rails, Phoenix, Spring Boot | – | None included. Packages do it |

**What THEIR users work around.**

- **Admin.** Django's looks old, so people add [Unfold](https://github.com/unfoldadmin/django-unfold) or [Jazzmin](https://github.com/farridav/django-jazzmin). Its developers [advise](https://groups.google.com/g/django-developers/c/479TIjEk1_g) writing own pages once the hooks are not enough. Others use [Filament](https://github.com/filamentphp/filament) (32,800 stars) and [Active Admin](https://github.com/activeadmin/activeadmin) (9,700). Those are projects as large as a framework.
- **API descriptions.** [springdoc](https://springdoc.org/) guesses from types while running, and needs annotations for the rest. Its list of questions has more than 60 entries. [drf-spectacular](https://github.com/tfranzel/drf-spectacular) does the same for Django.

**Verdict.**

- **Admin: not worth an RFC.** The demand is real, but it is a product of its own. It would fix how `wisp_orm` and `html` look before they have settled. A program can write a page for each table it needs.
- **API descriptions: not worth an RFC now.** No user needs one. `req.read` runs a closure, and a run with a recording `Fields` could list the fields, but replies are only values and say nothing before they are made. Look again when somebody outside wants to call an API made with wisp.

## Gaps, in order

1. **A browser for tests** (wisp, M). Three hand-made copies, and a mistake in one.
2. **Settings, read once and checked** (wisp, M). Together with options for all commands, a type for secrets, and `check`.
3. **Jobs that hang, wait or cannot be read** (wisp, S to M). Together with the age of the oldest job, `jobs:retry --all` and cancelling.
4. **Letters written once** (wisp_mail, M). Together with attachments, the page for development, and the end of `MailQueue`.
5. **Packages from elsewhere** (Finch, M to L). It matters most for people outside this repository.
6. **A timetable in local time** (wisp, S to M). Together with a clock for the queue.
7. **Files inside a program** (Finch, S to M).

Too small for an RFC: `orAgain()` for performers, public `orFail()`, a default command, a silent `JobLog` and one that writes to a logger, `MemoryMailer` that fails, a README for `wisp_mail`, a page on going live, `finch run --watch`.

A bug: `APP_HTTPS=false` turns HTTPS on in the starter. Smaller: `Every.daily(hour: 25, ...)` is accepted.

Not worth it: admin pages, API descriptions, generators, a console, batches and chains, cron strings, profiles, encrypted settings, APIs of mail providers.

## Not verified

- Nothing was run. The job that hangs, the unreadable job, `APP_HTTPS=false` and hour 25 come from reading the code.
- That Finch cannot put files into a program: I searched its guide and list of functions, not the compiler.
- Whether `SmtpMailer` can reach Mailpit. Mailpit may offer TLS, which I did not look up.
- Why roost has no timetable is a guess.
- Cells marked "not looked up". Spring's scheduling on every server, Rails' Dockerfile and Phoenix's compiling at the next request are from memory, not from a page I read for this.
- Issues and discussions were read by title, opening text or a search summary, not in full. Star counts show use, not quality.
- Sizes are estimates.

# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A large example project that demonstrates the Finch language through a web framework inspired by Swift's Vapor and by Laravel. The language, compiler and standard library live in the sibling checkout `../finch-lang`.

It has two goals, and both should inform design choices:

- **A showpiece for the language.** Be ambitious, and prefer designs that show what Finch does well: value types, actors, `par let`, typed errors, synthesized codecs.
- **A library someone could use.** `wisp` needs a coherent public API, documentation and tests of its own. Nothing specific to the demo app belongs in it.

It is a Finch workspace (`finch.toml`):

- `crates/wisp`: the web framework.
- `crates/wisp_crdt`: mergeable text, usable without the framework.
- `crates/wisp_cluster`: links between nodes that exchange what each lacks. It knows nothing about documents. Read its `README.md` before changing it.
- `crates/wisp_mail`: writing and sending mail, usable without the framework. See its `README.md`.
- `crates/wisp_input`: reading forms and JSON field by field, with every problem at once. `wisp` and `wisp_orm` use it, and it depends on nothing. See its `README.md`.
- `crates/wisp_orm`: structs as rows, queries, relations and migrations, usable without the framework. See its `README.md`.
- `crates/html`: pages as typed values, escaped unless told otherwise. It depends on nothing.
- `crates/wisp_queue`: jobs kept in the program's database, on top of `wisp_orm`. See its `README.md`.
- `crates/wisp_sessions`: sessions of `wisp.auth` kept in the program's database, on top of `wisp_orm`. See its `README.md`.
- `crates/wisp_tickets`: links that work once, such as for a new password, on top of `wisp_orm`. See its `README.md`.
- `crates/wisp_once`: work that is done once however often it is asked for, on top of `wisp_orm`. See its `README.md`.
- `crates/wisp_metrics`: numbers that a program counts, and the page for Prometheus. `wisp`, `wisp_queue` and `wisp_cluster` use it, and it depends on nothing. See its `README.md`.
- `crates/wisp_testing`: a browser for the tests of a program, without a network. For `[dev-dependencies]`, and used in `tests/` and in `*_tests.finch`. `wisp` itself cannot use it. See its `README.md`.
- `crates/wisp_files`: files that people send, kept in a folder or in S3, on top of `wisp`. See its `README.md`.
- `crates/wisp_cli`: the commands of a program (`serve`, `migrate`, `jobs:work`), and `wisp new`, which copies `crates/wisp_cli/starter` under another name. See its `README.md`.
- `crates/wisp_rtc`: sound and pictures between browsers, passed on by the server. It wraps the Rust library `str0m`. See its `README.md`.
- `apps/roost`: the second demo, video calls for up to 50 people. Its client is in Elm too. Read `PLAN.md` there first.
- `apps/folio`: the demo, a shared word processor. `apps/folio/client` is its browser side, written in Elm.

`folio` has accounts, sharing, rich text, tables, pictures, comments, suggested edits, presence and revision history. It runs on one node, or on several that each accept edits, also while cut off, and exchange what the others lack.

## Commands

Use the installed toolchain in `~/.cargo/bin`. The compiler embeds the standard library and needs the runtime (`~/.cargo/lib/libfinch_rt.a`) it was built with, so an old or mixed install can lack functions that are visible in `../finch-lang/stdlib`. `../finch-lang/target/release` may hold a different build; do not mix the two.

```sh
export PATH="$HOME/.cargo/bin:$PATH"

finch check --workspace        # type-check and isolation checks, fastest loop
finch test --workspace
finch test -p wisp             # one package
finch test -p wisp splitsPath  # tests whose name contains a substring
finch fmt --workspace          # add --check to verify only
finch lint --workspace         # -D warnings to fail on warnings
```

`wisp_orm`, `wisp_queue`, `wisp_sessions`, `wisp_tickets` and `wisp_once` also run on PostgreSQL and MySQL when `WISP_POSTGRES_PORT` and `WISP_MYSQL_PORT` are set. How to start both is at the top of `crates/wisp_orm/tests/databases.finch`. `wisp_files` tests S3 with `WISP_S3_PORT`, see its `s3_tests.finch`.

To run `folio`, build the client first. The program carries it (`[files]` in `finch.toml`), so build the program after the client. `--assets apps/folio/client/public` reads it at startup instead, and so does `--files` for roost.

```sh
apps/folio/client/build.sh
finch run -p folio --bin folio     # http://127.0.0.1:8080/, saves to ./folio.sqlite
```

Several servers that share everything:

```sh
apps/folio/cluster.sh              # three on this machine, http://127.0.0.1:8081/ to 8083
finch run -p folio --bin folio -- --node-address 10.0.0.1:7000 --peer 10.0.0.2:7000 --peer wss://south.example --cluster-secret-file secret
```

Each server lists all the others. The secret comes from that file or from `FOLIO_CLUSTER_SECRET`, never from an argument. Links between servers are encrypted, but the node address also serves `/livez`, `/readyz`, `/metrics` and `/peers` to anyone, so keep it on a private network. Pass `--renamed` once after copying a database to another server.

`finch run -p folio --bin folio -- --help` lists the other commands, and `settings --help` everything it can be told. Options without a command go to `serve`. Each setting is an option, a variable (`--mail-host`, `FOLIO_MAIL_HOST`) and a line in the TOML file that `--settings` names. `check` says what is wrong before a release.

Without a mail server, letters are saved in `./folio.sqlite-mail/` for a month, each with a page for the browser, and the log says so. The settings `mail.*` name a server, see `mail_settings.finch`. **`public-address` tells a real server from work on this machine**, in both apps and in the starter: without it, a program listens and answers on this machine only, and with it `database` and the secrets are required, and `https://` keeps cookies off plain HTTP. Behind a proxy, pass `--trusted-proxies` too.

To run `roost`: `apps/roost/client/build.sh`, then `finch run -p roost` for http://127.0.0.1:8080/ (`--listen` for another port). Its tests with browsers are at the end of its `PLAN.md`. Browsers give cameras only over HTTPS or to `localhost`, so for others put a proxy before it and pass `--public-address https://… --trusted-proxies <its address>`. The Rust part of `wisp_rtc` has a test of its own: `cargo test` in `crates/wisp_rtc/rust`.

Client tests of `folio`:

```sh
cd apps/folio/client && npm install && npx elm-test   # the pinned elm-test matches Elm 0.19.2
apps/folio/client/generate-vectors.sh                 # after changing either merge implementation
finch build -p folio --bin folio && node apps/folio/client/tests/browser.mjs   # real Chrome tabs, from the root; add part of a scenario's name to run it alone
node apps/folio/client/tests/cluster.mjs              # three servers, cut links and crashes. Needs openssl
node apps/folio/client/tests/load.mjs                 # up to 200 pages at once, and whether all have the same text. Needs release builds of folio and replays
```

The scenarios run in other browsers too, with `BROWSER=firefox`, `BROWSER=webkit` (`npx playwright-core install webkit` gets a matching build) or `BROWSER=safari` (after `sudo safaridriver --enable`, once). A step that a browser gives tests no way to take throws `Unsupported`, and its scenario is reported as skipped. `finch run -p folio --release --bin bench` times a long history, and with `--overlaps 1000` one paragraph under that many nested comments and suggestions.

Each test runs in a process of its own, one for each core at the same time, for at most 60 seconds. **Tests that share a table or a file say `@Test(sharing: "postgres")`**, with a name for what they share, and so does a test with `arguments:` whose cases use one database. One that measures time says `alone: true`. Only a failed test shows what it printed. **Test parsers, codecs and whatever has a second opinion with drawn values**, `func anyLogComesBack(_ draw: testing.Draw)`: 1,000 tries, and a failure is made small. After a change, run such a test once with `--seed 7 --tries 30000`.

If the toolchain is missing or stale, install it from `../finch-lang`:

```sh
./scripts/install-finch.sh
```

`finchc run file.finch` runs a standalone file, which is handy for trying out a language feature.

## Architecture of `wisp`

The core is the module `wisp`, in `crates/wisp/src` itself: errors, requests, replies, routes, the kernel, `Program` and the client's address. Most of these need each other, or add methods to each other's types, so they stay in one module. Optional parts are modules in folders below it, imported by themselves (`import wisp.security`, then `security.Csrf`):

| Module | Holds |
| --- | --- |
| `wisp.traffic` | `Allowance` and `RateLimit`, `Places`, load limits, `Maintenance` |
| `wisp.security` | `SecurityHeaders`, content policy, `SameOrigin`, `Cors`, trusted hosts and proxies, `KeyRing`, signed values, cookies and addresses, `Webhooks` |
| `wisp.sockets` | `converse`, `Talk`, `Outbox` |
| `wisp.delivery` | `asDownload`, `Assets`, `StaticFiles`, `CacheControl`, `Compress`, `ETag` |
| `wisp.observe` | `printable`, `AccessLog`, `Metrics`, `Health` |
| `wisp.auth` | Passwords, tokens, JWT, sessions, policies |
| `wisp.scenarios` | Only tests, of several parts together |

**The core never imports a part**, since Finch refuses import cycles. The parts import the core, and `auth` also `security` and `traffic`. What a part leaves in a request for the page (`req.cspNonce()`) is read by methods in the core's `page_tokens.finch`, because only a type's own module may add methods to it. `Next.reaching` lets a test run one middleware alone.

Requests and responses are immutable values; layers pass on modified copies.

- **Errors**: handlers and middleware return `Reply`, which is `Result<http.Answer, Abort>`. An `Answer` is whole or comes in pieces (`http.Answer.stream`, `events`, `file`), and a layer that wants the bytes calls `whole()`, which is nil for pieces. A domain error implements `AbortError`, after which `result.orAbort()?` works in any handler. `optional.orNotFound("bird")?` does the same for lookups. `req.read` and `req.sentForm()?.read` report every wrong field at once, and a `SentForm` can still be refused after it was read. **Their closure runs for wrong input too, with stand-ins, so it may only build the value**, never save or send. `renderAbort` turns an `Abort` into JSON or HTML and hides 5xx reasons unless told otherwise.
- **Pipeline**: `Middleware` is a trait, and `use("name") { req, next in ... }` takes a closure instead. `Next` walks an array of `any Middleware & Send` and then calls the handler. **Layers run before the body is read**, so a guard refuses early. A layer that needs the body calls `next.withBody(req)?` and passes the result on. `routes.accepting(bytes:)` sets how large a body may be.
- **Forms with files**: `routes.upload(path, limits:) { req, form in ... }`. The files wait in a temporary folder that is gone when the handler returns, so memory stays small. `form.fields` is a `SentForm`. A file that is too large is a wrong field of it, and everything else beyond the limits is a 413. No layer before such a route can call `withBody`. `html.Form.post` sees a file field and sets the encoding itself.
- **Routing**: `Routes` is an immutable list of routes, each with its middleware and its handler. `Signpost` finds the route of a path, with the rules of the standard router: `signpost_tests.finch` compares the two on random tables. `group` scopes both prefix and middleware. `use` affects only routes registered after it.
- **Addresses**: `req.segment("id")?` reads a part of the path as text, number or UUID. `Path<T>` is an address as a value, which registers a route (`get(at:)`) and makes the links to it. `{path...}` takes the rest of a path, only where nothing else fits and never below the prefix of a group that it is not in.
- **Applications inside others**: `routes.mount(forum.routes())` takes in routes that were made with `Routes.new(at: base)`. Such an application makes every address from its `Base`. Test it below a prefix as well as alone. `errorPage` draws the failures below a place.
- **Languages**: `routes.each(languages) { site, words in ... }` registers pages once for each language, below its tag. The words reach a handler as an argument, and hold the `Path`s too. Nothing is global. `languages.redirect` and `answer` are for addresses without a language. `tests/two_languages.finch` is a whole site.
- **Every sentence about a wrong field has a code of its own.** Give `Problem.of("taken", "is taken")` a new code for a new sentence, never one that is in use for another, since clients translate by it.
- **Files of the program** go through `delivery.Assets`, whose addresses carry a digest of the folder. A changed file shows after a restart.
- **Kernel**: `Kernel.new(routes)` checks the table. `use` adds global middleware, which runs around everything, including 404 and 405 answers and opening WebSocket requests. It answers HEAD through the GET route. It implements `http.HttpHandler`, renders the final `Abort` with the request id, and `Program.new(kernel).run(on:)` serves it and stops cleanly on signals.
- **Program**: a kernel with the work beside it. `beside("letters", onFailure: .stopTheProgram) { stop in ... }` lasts as long as the server and is told to stop after the last request. Never start such work in a scope of your own around `run`. The order in which everything stops is at the top of `program.finch`.
- **Trail**: a `Request` is a value, so outer middleware never sees what inner layers added. All copies of one request share a `Trail`. Outer middleware calls `req.facts()` after `next.call(req)` to learn the id, the route pattern and the user.
- **One id for a request and all it causes**: `kernel.tracing(current)`, where `current` is a `tasks.Scoped<trace.SpanContext?>` that the program makes. It is `req.id`, `X-Request-Id` and `trace_id` in the log. Loggers, clients and `queue.tracing` read the same key, see the top of `tracing.finch`. The kernel sets it, not a middleware, since sockets and answers in pieces outlast all middleware. What strangers send as an id is ignored without `acceptingIncoming: true`.
- **Observability**: `AccessLog`, `Metrics` and `ServerTiming` (in the core, with `req.timed`) are middleware. `Health` adds `/livez` and `/readyz`. Metrics are labelled by route pattern, never by path, and every value of a label is known when the counter is made. A package gives its numbers as `families(prefix:)`, and the program puts all lists on one `wisp_metrics.Page`. Pass anything a client chose through `printable` before logging it.

**Order of layers**, outermost first: `AccessLog`, `Metrics`, `TrustedProxies`, `TrustedHosts`, `HttpsRedirect`, `SecurityHeaders`, `Cors`, `SameOrigin`, sign-in (`Authenticate`), `CacheControl`, `Compress`, `ETag`, `StaticFiles`. A program with `wisp_cli` adds `TrustedProxies` with `settings.site.layers(on:)`. `Compress` must be outside `ETag`, and `SecurityHeaders` outside both. `MethodOverride` must be global, since it runs before routing.

**Do not protect routes by testing `req.path` in global middleware.** The path is still percent-encoded and the router matches decoded segments, so `/%61dmin` slips past. Put the guard in the route's `group`. Middleware that refuses says so with `isGuard`, or `use("name", guards: true)`, and routes that anyone may write to stand behind `wisp.OpenToAll`. `check` names those with neither. Who may do what is in `crates/wisp/README.md`: doors, and `wisp_testing.walk`, which every app here has a table for.

**How often somebody may do something is an `Allowance`**, the same one in a handler (`spend`) and in front of routes (`RateLimit`). `traffic.spend([...])` takes from all or from none. When something did not count after all, such as a right password, call `giveBack()` on what it returned. How many at the same time is `Places`.

**A `StoredLogin` is an account as it is stored now.** `PasswordLogin.check` answers with one, `Sessions.signIn` takes that very one, and `Sessions` looks the account up again at each request. The text that `PasswordLogin.hash` makes begins with a random mark, which each session keeps as its seal, so a new password ends every session and nobody has to delete any. Never look an account up a second time between the check and the sign-in. A redirect to an address that a request names goes through `wisp.localTarget`. `signingInNeedsNoPassword` keeps the way open for other ways in.

**What a visitor carries and brings back is signed with `Signed<T>`**, for a named purpose and with an end. A program has one `KeyRing`, from `s.key`, whose keys are written as `wispkey_…` and made with `keys:new`. How to change one is at the top of `keyring.finch`. What must work only once is a ticket of `wisp_tickets` instead. **What can arrive twice goes through `wisp_once`**: requests with an `Idempotency-Key`, messages of other services and jobs that change more than one row. Messages of other services go through `Webhooks.check`, behind `OpenToAll`.

**There is one idea of the client's address**, `req.clientIp()` in `client_address.finch`. It is what `TrustedProxies` accepted, or else the connection's own address, and nil if neither is known. `ByClientAddress` and `AccessLog` use it, so never read `X-Forwarded-For` yourself. Behind a proxy without `TrustedProxies`, everybody has the proxy's address and shares one allowance.

`Routes.socket` registers a WebSocket. The group's middleware runs on the opening request, so a guard covers sockets as well as pages. `runOpening` shows middleware an accepted socket as a 101 response, whose headers it may extend. **Hold a conversation with `sockets.converse`**, not with `websocket.accept`: typed messages, one writer, a limit for each page, and `stillAllowed`, since the guard is asked only when the socket opens. It ends with an `Abort`, whose status becomes the closing code (`closingCode`). After 1009 and 4400 to 4499 a page stays away, and after everything else it comes back. The rule for the page is at the top of `conversation.finch`. What follows the loop over `talk.next()` always runs, so leave the room there. `Outbox` is the bounded queue between many senders and one slow reader, and `close(abort)` ends its conversation with a reason. News that only counts when it is the latest is pushed `over` what it replaces.

## Architecture of `folio`

The folders of `apps/folio/src` are modules. Each may import only those above it in this table:

| Module | Holds |
| --- | --- |
| `model` | What a document means and what each role may do: layout, suggestions, verdicts, `permits`. No files, database or network |
| `past` | Revisions, versions and comparing them |
| `storage` | The database, facts, accounts, pictures, replication, the list of chores |
| `exports` | Files to download |
| `mail` | Letters, the `Registrar` and the `Caretaker` |
| `live` | Open documents, sessions, the socket's messages, `Library`, links to other nodes |
| `admission` | The only way from a request to a document or an account, and which status each error becomes |
| `web` | The HTTP API |
| the root | `app` and `routes` in `lib.finch`, `Folio` in `serving.finch`, commands |
| `scenarios` | Tests of several modules together, with the simulated cluster |

- A test of one module stands beside it, and any other goes in `scenarios`, which may import everything.
- `pub` here means "used by another folder", not a promise to anyone else. Leave it out until something needs it.
- Methods of `Store` and `Images` must be in `storage`. Work that needs a higher module belongs to a type of that module.

- **The merge algorithm exists twice**: `crates/wisp_crdt/src/text.finch` and `client/src/Text.elm`. They must agree on every history. `tests/Vectors.elm` holds histories generated by the Finch version, which the Elm tests replay. Each has a second form, a `Loom`, for applying a long history at once: a linked list with an index, since searching the blocks for every edit takes minutes for 100,000 of them. In Finch, `Text` keeps its blocks in `Pages` (`pages.finch`), so that a letter costs the same in a long document, and `plain_tests.finch` has the same rules in their plainest form to compare with. A change to the rules goes in all of these files.
- **An operation is the unit of everything**: it is what is sent, saved and replayed. Each has a site name and a gap-free sequence number, so a `Version` (last number seen per site) says exactly what a replica lacks. Reconnecting uses this in both directions.
- **Formatting is marks, everything else is records.** A `mark` stretches an attribute between two edges anchored to characters, and `rendered()` works out what each character looks like. Of names like `comment:x`, a character shows only the newest twenty (`layers.finch` and `Text/Layers.elm`), since showing all took time with the square of their number. Commands must not miss any, so they use `Claims.read`, never `Claims.annotate`. Paragraph attributes sit on the line break ending the paragraph, or on `Edge.end` for the last one. A `put` sets a named record beside the text; the newest wins.
- **`Text.apply` trusts its input; `Text.admit` does not.** Anything straight from a browser must go through `admit`, which also stops numbers that would overflow and trap.
- **The page tells refusals apart by their closing code.** 4409 is an edit that does not fit, after which a commenter's page starts over (`Connection.refused`). 4403 is lost access and final. For 4401 it asks over HTTP.
- **No message may pass 8 MiB**, or the conversation ends. A long history is sent as several `edit` messages before the `welcome`, and larger incoming edits are refused. The page keeps such parts in `Session.early` and shows nothing before the `welcome`, so whoever lost access never sees an old copy.
- **A page does not wait for the socket to get a long history.** It starts from its own copy, or else from `GET /edits` (compressed), and its `hello` names what it has, so the socket brings only the rest. See `begin` in `device.js`. A copy that cannot be used is fetched again and replaced.
- **`packs.finch` holds old edits a second time, in few bytes**, since a row and its JSON for each edit made opening slow. The rows are the only truth and packs may be deleted at any time. Whatever changes a row that exists must call `outdate`. A job makes the packs after a long document was opened. The form is `packing.finch` in `wisp_crdt`: count `packing` up when it changes.
- **An edit and what the list of documents shows of it are saved in one transaction** (`Store.append` with `title`).
- **`docket.finch` keeps the verdicts of a document up to date by page**, since judging the whole log for each letter of a suggestion was slow. It must agree with `verdicts.finch`, which `judgingByPageAgreesWithTheRule` checks. Set `docket` to nil when the log or the access changes in any other way than by new edits at its end.
- **A handler cannot forget to ask who is calling.** `web` is given `admission.Doors` and never a `Store`, `Library` or `Registrar`. `doors.reader`, `commenter` and `owner` let the caller in and hand the handler a `Readable`, `Commentable` or `Owned`, which has only what that role may do; `signedIn` hands it `Myself`. Without one of these there is nothing to call, so the code does not compile. Keep their fields private, add a new operation to the narrowest of them, and never let one hand out what is behind it. `apps/folio/tests/access.finch` visits the server's own list of routes as six people, so a new one needs a row there.
- **What people fill in is read in `web/forms.finch`** with `req.read`, so the page can show every mistake beside its field (`Field.view` and `Field.about` in the client). What only programs send, such as edits and versions, uses `req.json`. Rules for names and passwords are in `admission/entries.finch`, and `Store` checks them again.
- **`freshId` in `storage/ids.finch` names accounts, documents, invitations and events** by a UUID of version 4, and says why not 7. Older ids are shorter and stay, so never check the form of one. Sites and servers have short names of their own, since those stand in every edit.
- **`permits` in `access.finch` decides every change.** The client hides what a role may not do, but only the server's answer counts.
- **`Library` finds or opens a `Document`.** Its actor `Shelf` holds one `Place` for each, and the `Place` does the slow loading, so opening one long document holds up nobody else. `closeIdle` closes a document that nobody used for five to ten minutes. A `Document` that closed takes no more edits, so what brings edits or a page goes through `Library.join` and `Library.deliver`, which open it again, and nothing may keep a `Document` for later. What a new one must know has to be in the database or on the `Shelf`.
- **`Document` is an actor** that checks, saves, then broadcasts in one turn. Broadcasting only pushes to outboxes. An editor that falls too far behind is disconnected and catches up when it returns.
- **The page can be behind the document.** Each `intent` event names the revision the user was looking at, and `Session.perform` works out the edit against that screen. Working from the latest text instead would delete other people's edits. `Screen.elm` keeps at most two screens, because the editor reports each revision it shows and the next one waits for that.
- **A version is named by a `Version` map, never by a place in the log**, since edits can reach a server late. `Chronicle` lays out every character ever written once, so any version is a filter over it instead of a replay. `Historian` keeps recent ones in memory, outside the `Document`'s turn, and starts again when a verdict changes (`History.rulings`). A named version is an ordinary record, `version/<id>`.
- **The server checks everything.** The client's `Access.elm` only avoids offering what `access.finch` would refuse.
- **Sessions carry a seal** made from the password's hash and the `session-generation` fact, in `credentials.finch`. Changing either ends every session on every server that hears of it, in any order. `Library.disconnect` closes the open documents of someone whose sessions ended.
- **`Registrar` is the actor for mailed links**: confirming an address, choosing a new password and invitations. Its state is in facts, listed at the top of `registrar.finch`. Changes that need the password or end sessions go through it as well, with the seal that was checked, so that a request which began before a reset cannot finish after it. Only hashes of tokens are stored. A link carries its token after `#`, and the page sends it in a request body, so no log ever has it.
- **Each kind of job says how long an attempt may take** (`Performer.limit`). A letter gets more than the two minutes that `wisp_mail` allows, so that its own error is kept.
- **Letters are jobs** of `wisp_queue` in the server's own database, listed in `chores.finch`. A row says whom a letter is for and never holds a link: `Caretaker` makes the link when it sends the letter, and each attempt adds one without spoiling the earlier ones. The state of an invitation (`invite`) and the hashes of its links (`invite-link`) are separate facts, so a late letter cannot bring back an invitation that was withdrawn on another server.
- **A replaced address can still win the account back for a week** (`former_addresses.finch`), so that somebody who learned the password cannot take the account by changing the address. The fact `email-former` holds the old one, and a reset through it restores it. An address held for less than a week gets no such week while an older one has it.
- **Never let a reply depend on whether an address has an account.** `/password/forgot` only queues a job, and the `Caretaker` does the lookup. Titles and names in letters go through `wisp_mail.quotable`, because strangers choose them.

- **The queue waits its turn.** It uses the database through `Turns`, because only one write at a time may run in a server (`journal.turn`). `Store.write` also takes the file's lock before it reads, so that `folio jobs:retry` can run beside the server. Do not add a command that does the jobs in another process: its `Registrar` would not know of the server's.
- **`unused_images.finch` deletes a picture only if no edit in the whole log names it**, a month after that was first noticed (`<hash>.unused` beside the file). A server that knows of others keeps every picture that has a fact, since another server may hold the edit.

### Several servers

- **Two kinds of thing are shared: document edits and facts.** Everything another server needs goes through `store.append` or `setFact` in `facts.finch`, which save it with a stamp. The tables `accounts`, `sessions`, `documents` and `grants` are made from facts by `projections.finch`, so never write to them directly. `settings` and `seen` belong to one server.
- **Whatever a server accepts goes through `Store.write`**, which hands out stamps and commits in the same order. A stamp taken outside it can be skipped by the other servers for ever.
- **A server in a cluster saves under a new name each time it starts** (`journal.log`), while `journal.node` is its lasting name. A database restored from a backup therefore never reuses stamps, and gets back what it lost. Everything that is stamped must use `log`.
- **An edit counts if its author's role allowed it when a server first accepted it**, by stamp. `AccessHistory` holds every change of access and works this out anew, so the verdict is never saved or sent between servers. An edit that does not count is `void`: a void insertion is invisible but keeps its place, and other void changes do nothing. Its text can still be built on.
- **The log is sorted by stamp, then server.** All servers have the same order, hence the same revisions. An edit that two servers accepted counts from the first time.
- **`saved` and `kept` are two promises.** `saved` means that this server has a page's edits up to a number, so closing the page loses nothing. `kept` means that every server has them. Until then the page and its browser hold on to them, since the next server may lack them. An edit that builds on text a server has not received waits there (`waiting`). An edit is on one server's disk when it is accepted, and on the others moments later. If that disk is lost in between, only the author's browser still has it. Waiting for a second server before accepting was rejected, because a server that is cut off must go on working.
- **Edits that outlived their page come back over HTTP**, to `POST /unsent` in `unsent_api.finch`, with the identity that made them. Any server takes them, and the answer says how far `saved` and `kept` are. Sending one twice does no harm.
- **A mailed link works once on servers that can reach each other.** While they are apart it can be used once on each side. For an invitation both people then have access. For a new password the later one counts.
- **Pictures follow the facts.** `Images.expect` notes the files a server lacks, and `node.finch` fetches them over the links. Until then the route answers 503 and the page tries again. If the only server with a file is lost before that, the browser that added it has to come back.
- **A server that has not heard of an account or document yet answers 503**, not 401 or 404 (`isUnheard`), and the page tries again. Otherwise a page that moved to another server would sign its user out.
- **Nobody is locked out when a name is taken twice.** The older account keeps it and the other becomes `name~` and part of its id. See `settleName`.
- **`cluster_simulation_tests.finch` runs three servers and four pages in random order.** After a change to any of this, run it with a few hundred more seeds. It also packs edits and closes documents at random moments. `simulated_writing_tests.finch` says what the people in it do. `cluster_attack_tests.finch` holds the histories it seldom or never produces.

### Suggested edits

A suggestion is named `<site>-<number>`, after the site that began it. It is made of marks, and its replies and outcome are records. The rules for what a commenter may do are at the top of `verdicts.finch`.

| Mark or record | Meaning |
| --- | --- |
| `suggest-insert:<name>` | This text is proposed. Clearing the mark accepts it. |
| `suggest-delete:<name>` | This text is proposed for removal. Clearing it keeps the text. |
| `suggest-format:<name>` | A look is proposed, as JSON `{"at": ms, "set": {...}}`. Clearing it drops the proposal. |
| `suggestion/<name>/reply/<site>/<n>` | A reply, like a comment. |
| `suggestion/<name>/decision` | For the activity list only. Nothing trusts it. |

- **These marks speak about characters by id, not by place.** `Before a` to `After b` covers what that site numbered from a to b, so text that others type inside is not covered, and accepting cannot take in words nobody saw. Never read them from `Text.drawing` or `rendered()` alone, which go by place. Use `Claims.annotate` in Elm and `rendered(text, claims)` in Finch.
- **Tables and pictures are suggested with the same marks.** New cells are claimed line breaks. A row, column or table that should go has `"gone": "row"` (or `column`, `table`) in the `suggest-format` of its cells' line breaks, and accepting that sets the usual record. `TableEdit.plan` works out what a command changes, `TableEdit` carries it out for editors and `Suggest/Tables.elm` proposes it. `SuggestShapeTest.elm` checks that accepting gives what editing would have given.
- **`verdicts.finch` decides which of a commenter's edits count**, from the whole log in its order, so servers agree even if an insertion and its claim arrive apart. A page must still send both in one message, which `bonds` sees to when a long history is cut into parts. `hostile_tests.finch` tries random batches against the rule. `Proposed.elm` is the client's version.
- **Anything that leaves the document as finished text**, such as an export, must go through `withoutSuggestions`.
- **Two people on the same words** have two suggestions. Accepting one that removes the words ends the other.
- **An editor typing inside a suggestion** types ordinary text, which stays if the suggestion is rejected.
- **A proposed paragraph break** shows as a pilcrow. Rejecting it leaves no trace, and accepting the removal of a break joins the paragraphs as deleting it would.
- **Accepting while the author still types** accepts what was on the editor's screen. The rest stays proposed. If the author was taking back words just accepted, one server refuses that and their page starts over with a notice. Across two servers the deletion wins.
- **Undo** of a decision makes it a proposal again. Undo by a commenter never touches accepted text.
- **Restoring a revision** changes accepted text only. Open suggestions stay open where their words remain, and old ones do not return.
- **Comments** may sit on proposed text and lose their place if it is rejected.

### The client

- **JavaScript owns the caret, Elm owns the document.** `client/editor/*.js` is a `contenteditable` element that turns `beforeinput` into intents and draws what Elm sends back. Neighbouring list items share a `<div role="list">`, which is for screen readers and has no box (`inLists` in `grid.js`), so code that walks paragraphs must look inside it. The element reads its own text back only after the browser changed it unasked, which means input method composition. Elm draws synchronously for `intent` because the listener stops propagation, so keep that. `build.sh` joins these files into `public/elm.js`, and `public/folio.js` holds the socket and other ports.
- **`Rich.elm` says what a command means**, in operations. A paragraph's style is on the line break that ends it, so splitting and joining must decide which style survives. `Style.match` changes only the attributes that differ, and paste, undo and restore all end with it.
- **`device/*.js` keeps unsent edits and copies of documents in IndexedDB**, by account. Rows are marked `saved` once a server has them and deleted once every server has. Any tab may hand over stored edits, but only the page that was given a site name writes new ones under it, and no site name outlives its page. An offline page claims a spare identity in one transaction, so two tabs never share one. Signing out clears everything. Never store a password or session there.
- **`public/worker.js` serves the app's own files when the server is away**, and nothing else. The server puts a digest of the files into it, so a changed file makes a new worker. An added file has to be listed there and in `lib.finch`.
- **Undo never takes an operation back.** `Undo.elm` reverses a step with new edits. Deleted characters return as copies, and `Copies.elm` works out how a copy should look. Its fuzz tests in `RichTest.elm` find mistakes quickly, so run them with `--fuzz 2000` after a change.
- **Treat the document as hostile when drawing.** Text is set as text, colours and styles come from fixed lists, and links pass `safeLink` each time they are drawn. The page's security policy blocks inline styles and scripts, so set styles from script, not through a `style` attribute.
- `Suggest.elm` is what `Rich.elm` is while suggesting. `SuggestTest.elm` checks by fuzzing that nothing it or undo makes would be refused, so run it with `--fuzz 2000` too.
- The names an attribute may have are in `content_marks.finch`, `Style.elm` and `editor/draw.js`. Change them together.
- A payload without a label in a Finch enum is encoded as `_0`, as in `welcome`.

### Pictures, tables and files

- **A picture is one character, U+FFFC**, with the attributes `image` (`<sha256>-<width>x<height>`), `alt` and `width`. The bytes are in `<database>.images/`, named by hash. A fact of kind `image` says which document a picture belongs to, and that decides who may fetch it.
- **A table is not stored.** The line break that ends each paragraph in a cell has `cell` = `<table>/<row>/<column>`, all three unique names. Column names sort into column order, and rows come in the order they first appear. The rules are listed in `src/model/layout.finch` and exist three times: there, in `client/src/Grid.elm` and in `client/editor/grid.js`. The `strangeTables` browser scenario compares the page with the server on random marks.
- **New cells take ids well ahead of the clock** (`Text.leap`, used by `addBreaks`), so that what somebody else types at the same place at the same moment lands after them and not inside.
- **A name does not say which table.** A table can still be cut in two, for example by a page that was offline for long, and both parts keep the name. Find a table by a position (`Grid.at`), and never edit from a cell's first paragraph to its last, since others may lie between.
- **Removing a row or column** empties its cells and sets the record `table/<table>/gone/<name>`. It is shown again if someone wrote in it meanwhile, so no words vanish.
- **`Tables.perform` is where every editing command starts.** It handles what touches more than one cell and leaves the rest to `Rich.perform`. `Cut.elm` decides which line breaks a deletion may take.
- **Anyone who may suggest may upload a picture**, but only until a document has 500, so that editors keep the other half of its 1,000.
- **A picture whose only server is lost** comes back from the browser that added it. `device.js` keeps added pictures for a week and `offerPictures` asks each server it connects to. Uploading one that is attached and missing does not count towards any limit.
- **Imports happen in the browser** (`editor/import.js`, with `word.js`, `markdown.js` and `unzip.js`). Every format ends as the paragraphs that `paste.js` makes, so the same filter applies and the server sees ordinary edits. The `ourOwnFilesComeBack` scenario checks that exports survive the trip.
- **Nothing in a Word file may vanish without a word.** Comments become threads under the name of whoever imports, and each message begins with its author, since nobody can write as somebody else. Runs carry the numbers of their comments in `notes`, and after the text is in, a `remark` intent places them. Folio has no headers or footers, so those stand around the text, and a watermark is left out and named. What moved or had to be left out is in `told`, which the page shows. The comments belong to the undo step of the import (`Rewind.remark`), and a conversation that somebody has joined stays.
- **Exports** (`export*.finch`) all start from the blocks of `layout.finch`. Each escapes everything itself. Element order in `export_docx.finch` matters to Word. A Word file has the comments too (`remarks.finch` reads them, `export_docx_comments.finch` writes them), unless asked for with `?comments=no`. `steps` there must list the runs in the order `export_docx.finch` writes them. `heft` refuses documents that would swell: one mark can put a long address on a million lines.

### Footnotes and endnotes

- **The words of a note stand in the text where its number shows**, between two characters U+FFFC with the attribute `note` = `<name>/open` (`<name>/end` for an endnote) and `<name>/close`. So the merge rules know nothing of notes, and a note moves, is suggested and is undone with its sentence. Numbers are never stored. Endnotes are counted by themselves, in Roman numerals.
- **Which marks go together** is said at the top of `src/model/layout.finch`, and `client/src/Notes.elm` and `client/editor/notes.js` follow it. A mark on its own shows nothing and its words stay in the text, so none vanish. The `strangeNotes` browser scenario compares page and server on random marks.
- **A note has no line breaks**, since they would end the paragraph around it. U+2028 parts its paragraphs. The page draws it as a `<br>`, and `linesOf` splits at it for exports. `Notes.prepare` runs before every command, also when suggesting: a range that reaches into a note takes in all of it, and what cannot be in a note goes after it. `NotesTest.elm` fuzzes this.
- **On the page a note is one thing as long as all its text**, so characters of the document and of the page differ. `toPage` and `toDocument` convert. Take a run's length from `run.size`, never from its text, and find the paragraph or note of a position with `holderAt`.
- **A selection cannot begin in the text and end in a note**, though the notes are drawn below. `withinOne` in `editor.js` settles that.
- The number is an empty element with `contenteditable="false"`. Without that, Chrome types before the number when the caret is after it.
- Notes of other programs come in through `bringNotes` in `paste.js`, which Markdown uses as well.

## Packages in `crates`

- They name each other by path, so that a package can be moved out of this workspace as it is.
- Proposals are in `rfcs/` of a package, with an index in `crates/wisp/rfcs/README.md`. Build nothing from one that is only proposed.
- `crates/wisp_cli/starter` is a real member of the workspace, so its tests cover what `wisp new` makes. The program `wisp` carries the folder. The word `starter` in its files becomes the name of the new project, so use it for nothing else there. Files in new folders are copied only if `starting.finch` lists the folder.

## Architecture of `roost`

`model` holds rules without clocks or tasks, `storage` the database, `live` the calls, `web` the HTTP API. How it works and what was measured is in `apps/roost/PLAN.md`.

- **A `Room` is an actor that decides and never touches sound or pictures.** `wisp_rtc` passes those on, and the room only tells each `Line` whom to show and hear.
- **Only the server's word counts.** Muted means that the room stops passing sound on. Whoever has not been let in is in `knocking`, not in `guests`, and gets no answer to an offer.
- **Who may come in is in the database (`Answer`), and the room also remembers whom it sent away (`barred`)**, since a page may have asked the database just before that.
- **Each `rooms.take` needs a `give`.** A room is there from its first page to its last, and nothing said in it is saved.
- **The sizes of a camera are in two places**: `sharp` in `live/room.finch` or `Rates.usual()` in `wisp_rtc`, and `SMALL_CALL` and `USUAL` in `call.js`. Change them together. The browser scenarios need a machine with little else to do.
- **JavaScript owns the camera and the connection (`client/public/call.js`), and Elm everything that is seen.** `<roost-video place="3">` shows what the server sends on that place.
- The messages are in `src/live/messages.finch` and `client/src/Protocol.elm`. Change them together.

## Finch constraints that shape this code

Bugs in Finch itself, each with a program that shows it, are in `finch-issues/README.md`. Add new ones there, and only with a repro that was run.

- Modules cannot import each other in a circle, not even through `@Test import`. Only a type's own module may write `impl Type`, while a trait may be implemented anywhere in the package. Nothing can be exported again under another module's name, except a type through `typealias`.
- A file in `src` whose name ends in `_tests.finch` belongs to the tests as a whole: helpers in it can use `[dev-dependencies]`, and ordinary code cannot use them. `finch check` does not read it, only `finch test` and `finch lint` do.
- `finch test name` can drop the tests that do not match before it compiles, so it says nothing about whether they compile. `finch lint` checks them all. Finished test programs are kept, so a second run without changes takes seconds.
- `Semaphore` traps without at least one permit, so `Semaphore(0)` cannot be a signal. See `Outbox`.
- A stored closure can be shared between tasks only if its type says `& Send`, as in `((Request) -> Reply) & Send`. It may not write to a captured `var`. Use such a closure for one function that an application passes in, and a trait for what has a name, settings or several methods.
- An associated value of an enum can have a default, so give one to a field that is added to a client message.
- `cli` has `strings` and `ints` for an option that may be repeated, as `--peer` is. `string` and `int` give the last one.
- `websocket` refuses a `tlsConfig` for `ws://`.
- Module-level `let` accepts only constants, `Atomic` and `Service`. A `tasks.Scoped` key has to live in a value.
- Defaults, `static let` and module-level `let` must be compile-time constants. Lists, dictionaries, structs and enum cases of constants are accepted. So a fixed table is a `let` of the module, made once and shared by all tasks, and not a function. A call such as `Key.of(…)` is not, so the columns of a model are `static let` and its `key()` is a function.
- Name the parts of a tuple where it is unwrapped: `guard let (name, value) = strings.splitOnce(…)`.
- Every step of an optional chain needs its own `?.`, as in `reply.ok()?.headers?.get("X")`.

## Where to look things up

- `../finch-lang/guide/src/`: the authoritative language guide. Start with `syntax.md`; `stdlib/` has a guide per library topic.
- `../finch-lang/stdlib/<module>/*.finch`: signatures and doc comments. The pages in `guide/src/api/` are placeholders until the book is built.
- `../finch-lang/stdlib/native-docs.tsv`: compiler-supplied APIs with no Finch source, such as `json.encode`, `tasks.sleep` and the collection methods.
- `../finch-lang/AGENTS.md`: Finch style conventions, including the target of 500 lines or fewer per file and tests in `*_tests.finch`.

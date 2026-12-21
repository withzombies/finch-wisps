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
- `crates/wisp_mail`: writing and sending mail, usable without the framework.
- `apps/folio`: the demo, a shared word processor. `apps/folio/client` is its browser side, written in Elm.

The plan is to grow `folio` into a distributed server: several nodes that each accept edits and exchange what the others lack. Today it runs on one node, with accounts, sharing, rich text, comments, presence and revision history. Clustering does not exist yet.

## Commands

Use the toolchain built in the sibling checkout. The `finch` in `~/.cargo/bin` can be older, and the compiler embeds the standard library, so a stale binary can lack functions that are visible in `../finch-lang/stdlib`.

```sh
export PATH="$PWD/../finch-lang/target/release:$PATH"

finch check --workspace        # type-check and isolation checks, fastest loop
finch test --workspace
finch test -p wisp             # one package
finch test -p wisp splitsPath  # tests whose name contains a substring
finch fmt --workspace          # add --check to verify only
finch lint --workspace         # -D warnings to fail on warnings
```

To run `folio`, build the client first. The server reads it at startup.

```sh
apps/folio/client/build.sh
finch run -p folio --bin folio     # http://127.0.0.1:8080/, saves to ./folio.sqlite
```

Without a mail server, letters are saved in `./folio.sqlite-mail/` and the log says so. `--mail-settings file.toml` or `FOLIO_MAIL_*` variables name a server, as listed at the top of `mail_settings.finch`. A mail server also needs `FOLIO_PUBLIC_ADDRESS`, which the links in letters start with. Behind a proxy, pass `--trusted-proxies`.

Client tests:

```sh
cd apps/folio/client && npm install && npx elm-test   # the pinned elm-test matches Elm 0.19.2
apps/folio/client/generate-vectors.sh                 # after changing either merge implementation
finch build -p folio --bin folio && node apps/folio/client/tests/browser.mjs   # real Chrome tabs, from the root; add part of a scenario's name to run it alone
```

If the toolchain is missing or stale, rebuild it from `../finch-lang`:

```sh
cargo build --release --locked -p finch-pkg -p finchc -p finch-lsp -p finch-rt
```

`finchc run file.finch` runs a standalone file, which is handy for trying out a language feature.

## Architecture of `wisp`

All files in `crates/wisp/src` form one module and see each other's private declarations. Requests and responses are immutable values; layers pass on modified copies.

- **Errors**: handlers and middleware return `Reply`, which is `Result<http.Response, Abort>`. A domain error implements `AbortError`, after which `result.orAbort()?` works in any handler. `optional.orNotFound("bird")?` does the same for lookups. `renderAbort` turns an `Abort` into JSON or HTML and hides 5xx reasons unless told otherwise.
- **Pipeline**: `Middleware` is a trait. `Next` walks an array of `any Middleware & Send` and then calls the handler.
- **Routing**: `Routes` is an immutable builder over the standard library's `http.RouterBuilder`. `group` scopes both prefix and middleware. `use` affects only routes registered after it.
- **Kernel**: `Kernel.new(routes)` checks the table. `use` adds global middleware, which runs around everything, including 404 and 405 answers and opening WebSocket requests. It answers HEAD through the GET route. It implements `http.HttpHandler`, renders the final `Abort` with the request id, and `run(on:)` or `serve(server)` stop cleanly on signals.
- **Exchange**: the standard router passes route closures only the wire request. The kernel binds `Routes.slot`, a `tasks.Scoped<Exchange?>`, to carry the enriched `Request` in and an `Abort` back out. Without an exchange (a bare `routes.build()` in a test), a route closure renders its own errors.
- **Trail**: a `Request` is a value, so outer middleware never sees what inner layers added. All copies of one request share a `Trail`. Outer middleware calls `req.facts()` after `next.call(req)` to learn the id, the route pattern and the user.
- **Observability**: `RequestId`, `AccessLog`, `Metrics` and `ServerTiming` are middleware. `Health` adds `/livez` and `/readyz`. Label metrics by route pattern, never by path, and pass anything a client chose through `printable` before logging it.

**Order of layers**, outermost first: `RequestId`, `AccessLog`, `TrustedProxies`, `TrustedHosts`, `HttpsRedirect`, `SecurityHeaders`, `Cors`, sign-in (`Authenticate`), `CacheControl`, `Compress`, `ETag`, `StaticFiles`. `Compress` must be outside `ETag`, and `SecurityHeaders` outside both. `MethodOverride` must be global, since it runs before routing.

**Do not protect routes by testing `req.path` in global middleware.** The path is still percent-encoded and the router matches decoded segments, so `/%61dmin` slips past. Put the guard in the route's `group`.

**There is one idea of the client's address**, `req.clientIp()` in `client_address.finch`. It is what `TrustedProxies` accepted, or else the connection's own address, and nil if neither is known. `ByClientAddress` and `AccessLog` use it, so never read `X-Forwarded-For` yourself. The connection's address comes from `http.Request.peer`, which older toolchains lack. Until the toolchain has it, `connectedAddress` answers nil, and its comment has the one line to change. Without it `TrustedProxies.networks`, and so folio's `--trusted-proxies`, matches nothing. `sharedSecret` and `assumingOnlyProxiesConnect` still work.

`Routes.socket` registers a WebSocket. The group's middleware runs on the opening request, so a guard covers sockets as well as pages. `runOpening` shows middleware an accepted socket as a 101 response, whose headers it may extend. `Outbox` is the bounded queue between many senders and one slow reader.

## Architecture of `folio`

- **The merge algorithm exists twice**: `crates/wisp_crdt/src/text.finch` and `client/src/Text.elm`. They must agree on every history. `tests/Vectors.elm` holds histories generated by the Finch version, which the Elm tests replay.
- **An operation is the unit of everything**: it is what is sent, saved and replayed. Each has a site name and a gap-free sequence number, so a `Version` (last number seen per site) says exactly what a replica lacks. Reconnecting uses this in both directions.
- **Formatting is marks, everything else is records.** A `mark` stretches an attribute between two edges anchored to characters, and `rendered()` works out what each character looks like. Paragraph attributes sit on the line break ending the paragraph, or on `Edge.end` for the last one. A `put` sets a named record beside the text; the newest wins.
- **`Text.apply` trusts its input; `Text.admit` does not.** Anything straight from a browser must go through `admit`, which also stops numbers that would overflow and trap.
- **No message may pass 8 MiB**, or the socket drops it. A long history is sent as several `edit` messages before the `welcome`, and larger incoming edits are refused.
- **`permits` in `access.finch` decides every change.** The client hides what a role may not do, but only the server's answer counts.
- **`Document` is an actor** that checks, saves, then broadcasts in one turn. Broadcasting only pushes to outboxes. An editor that falls too far behind is disconnected and catches up when it returns.
- **The page can be behind the document.** Each `intent` event names the revision the user was looking at, and `Session.perform` works out the edit against that screen. Working from the latest text instead would delete other people's edits. `Screen.elm` keeps at most two screens, because the editor reports each revision it shows and the next one waits for that.
- **The server checks everything.** The client's `Access.elm` only avoids offering what `access.finch` would refuse.
- **Sessions carry a seal** made from the password's hash and the `session-generation` fact, in `credentials.finch`. Changing either ends every session on every server that hears of it, in any order. `Library.disconnect` closes the open documents of someone whose sessions ended.
- **`Registrar` is the actor for mailed links**: confirming an address, choosing a new password and invitations. Its state is in facts, listed at the top of `registrar.finch`. Changes that need the password or end sessions go through it as well, with the seal that was checked, so that a request which began before a reset cannot finish after it. Only hashes of tokens are stored. A link carries its token after `#`, and the page sends it in a request body, so no log ever has it.
- **Never let a reply depend on whether an address has an account.** `/password/forgot` only queues a `ResetLetter`, and the mail worker does the lookup. Titles and names in letters go through `quotable`, because strangers choose them.

### The client

- **JavaScript owns the caret, Elm owns the document.** `client/editor/*.js` is a `contenteditable` element that turns `beforeinput` into intents and draws what Elm sends back. It reads its own text back only after the browser changed it unasked, which means input method composition. Elm draws synchronously for `intent` because the listener stops propagation, so keep that. `build.sh` joins these files into `public/elm.js`, and `public/folio.js` holds the socket and other ports.
- **`Rich.elm` says what a command means**, in operations. A paragraph's style is on the line break that ends it, so splitting and joining must decide which style survives. `Style.match` changes only the attributes that differ, and paste, undo and restore all end with it.
- **Undo never takes an operation back.** `Undo.elm` reverses a step with new edits. Deleted characters return as copies, and `Copies.elm` works out how a copy should look. Its fuzz tests in `RichTest.elm` find mistakes quickly, so run them with `--fuzz 2000` after a change.
- **Treat the document as hostile when drawing.** Text is set as text, colours and styles come from fixed lists, and links pass `safeLink` each time they are drawn. The page's security policy blocks inline styles and scripts, so set styles from script, not through a `style` attribute.
- The names an attribute may have are in `access.finch`, `Style.elm` and `editor/draw.js`. Change them together.
- A payload without a label in a Finch enum is encoded as `_0`, as in `welcome`.

## Finch constraints that shape this code

- `Semaphore` traps when released above its starting count, so `Semaphore(0)` cannot be a signal. See `Outbox`.
- Interpolating a `UnicodeScalar` prints its type name. Use `String.fromScalars`.

- A struct that stores a closure is not `Send`, so it cannot be shared with the server's tasks. The compiler exempts only the standard router's private `RouteAction`. This is why `Routes` registers handlers through `http.RouterBuilder` and why middleware is a trait instead of a stored closure.
- Module-level `let` accepts only constants, `Atomic` and `Service`. A `tasks.Scoped` key has to live in a value.
- Field defaults must be compile-time constants. `[]` is accepted, `[:]` is not.
- `guard let (a, b) = optionalTuple` does not work. Unwrap first, then destructure.
- Every step of an optional chain needs its own `?.`, as in `reply.ok()?.headers?.get("X")`.
- `Result` has no `Display`. Print one with `f"{value!r}"`.
- Synthesized SQL row decoding (`sql.queryAllDecoded` and friends) fails on `Float64` fields.

## Where to look things up

- `../finch-lang/guide/src/`: the authoritative language guide. Start with `syntax.md`; `stdlib/` has a guide per library topic.
- `../finch-lang/stdlib/<module>/*.finch`: signatures and doc comments. The pages in `guide/src/api/` are placeholders until the book is built.
- `../finch-lang/stdlib/native-docs.tsv`: compiler-supplied APIs with no Finch source, such as `json.encode`, `tasks.sleep` and the collection methods.
- `../finch-lang/AGENTS.md`: Finch style conventions, including the target of 500 lines or fewer per file and tests in `*_tests.finch`.

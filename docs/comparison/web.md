# The web framework compared with seven frameworks

24 December 2026. Wisps commit 90d5b11, Finch 2704fca6. The code of `wisp`, `wisp_cluster`, `folio`, `roost` and the starter was read, with the files of Finch's standard library that they use. Nothing was built, run or measured. The seven are Django, Drupal, Laravel, Rails, Spring Boot, Ktor and Phoenix. Their documentation was read on the same day.

"Library" below means Finch's standard library. Counts leave out tests, and most come from searching the text, so they may be off by one or two.

**The most important fact first.** The library already has `http.Answer` (pieces, server-sent events, files with ranges), `http.Intake` (decide before the body arrives), `http.MultipartReader` and `sync.Cache`. `wisp` uses none of them. Most gaps here are therefore work in `wisp`. The text under "today" in RFC 0002 and RFC 0004 is older than that.

## Requests and parameters

- **What it does today.** `Request` is a value with the method, the path, decoded query values and the parameters of the route ([request.finch:27](../../crates/wisp/src/request.finch#L27)). `param` gives `String?` ([request.finch:59](../../crates/wisp/src/request.finch#L59)). `intParam` gives a 404 for anything but a number, and `queryInt` a 400. `read`, `readForm` and `json` read the body and name the wrong fields. A middleware can attach a string under a name with `withLocal` ([request.finch:202](../../crates/wisp/src/request.finch#L202)).
- **How its users use it.** Folio calls `req.read` 14 times and `req.json` 3 times, for what only programs send. Roost calls `read` 3 times, the starter `readForm` once. `param` is used 6 times, `query` once, `withLocal` twice. Nobody uses `intParam` or `queryInt`. All ids in the apps are text.
- **Their workarounds.**
  - Every one of the 6 uses of `param` replaces nil by an empty string: [folio/admission/doors.finch:98](../../apps/folio/src/admission/doors.finch#L98), [folio/web/content_api.finch:39](../../apps/folio/src/web/content_api.finch#L39), [folio/web/content_api.finch:50](../../apps/folio/src/web/content_api.finch#L50), [folio/web/account_api.finch:109](../../apps/folio/src/web/account_api.finch#L109), [roost/web/rooms_api.finch:47](../../apps/roost/src/web/rooms_api.finch#L47), [roost/web/rooms_api.finch:53](../../apps/roost/src/web/rooms_api.finch#L53). The shortest is `let id = req.param("id") ?? ""`. If the name in the route and the name in the handler differ, every request is a 404 and nothing says why. No such mistake was found in the code.
  - Folio passes a flag as text: `req.withLocal("unheard", "session")` ([folio/admission/doors.finch:77](../../apps/folio/src/admission/doors.finch#L77)), read back by the same name at line 88.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`path("articles/<int:year>/", …)`](https://docs.djangoproject.com/en/6.0/topics/http/urls/) | Better: converted before the view, also `uuid`. Worse: type and view are not checked together |
| Drupal | [`type: entity:node` in the route](https://www.drupal.org/docs/8/api/routing-system/parameters-in-routes/parameter-upcasting-in-routes) | Loads the thing itself. Hides a query |
| Laravel | [`fn (User $user) => …`](https://laravel.com/docs/13.x/routing#route-model-binding) | Short. Hides a query, and nested parameters need `scopeBindings` |
| Rails | `params[:id]` | Not looked up |
| Spring | `@PathVariable` | Not looked up |
| Ktor | [`get<Articles.Id> { it.id }`](https://ktor.io/docs/server-resources.html) | Best: one class for route, parameters and links |
| Phoenix | `%{"id" => id}` in the arguments | Not looked up |

- **What THEIR users work around.**
  - Bodies that can be read only once. Ktor has a plugin, [DoubleReceive](https://ktor.io/docs/server-double-receive.html), to avoid `RequestAlreadyConsumedException`. `wisp` has no such problem while bodies are whole. It will get it with streaming, so a body that has not been read must be an error with a clear text, as RFC 0002 says.
  - Laravel needs [scoped bindings](https://laravel.com/docs/13.x/routing#implicit-model-binding-scoping), because loading a child by its id alone does not ask whether it belongs to the parent. This is the danger of loading from the route.
- **Verdict. Improve, in `wisp`, S.** No RFC of its own; it fits the RFC on routes below.
  - `req.segment("code")?` gives the text. A name that the route does not have is a 500 whose reason names it, never a 404.
  - `uuidParam` beside `intParam`, since new tables use UUIDs.
  - Leave loading rows from the route out. Folio's `doors` shows the better pattern: the same step loads and asks for permission.
  - A typed `local` is worth a thought, but two uses are too few.

## Routes and Signpost

- **What it does today.** `Routes` is an immutable list, with groups for prefix and middleware ([routes.finch:33](../../crates/wisp/src/routes.finch#L33)). `Signpost` finds a route by segments; a word wins over a parameter ([signpost.finch:29](../../crates/wisp/src/signpost.finch#L29)). A collision is an error at the start. `Kernel.url(for:with:)` makes the path of a named route ([kernel.finch:73](../../crates/wisp/src/kernel.finch#L73)).
- **How its users use it.** Folio registers about 47 routes and 2 sockets, roost about 10 and 1, the starter 3. The starter names 2 routes and `Health` 2. **Nobody calls `url(for:)`** outside `wisp`.
- **Their workarounds.**
  - Folio registers one page 8 times, for `/`, `/login`, `/d/{id}`, `/account` and four more ([folio/lib.finch:73](../../apps/folio/src/lib.finch#L73) to 80). Each is `.get("/login") { _ in wisp.html(assets.page) }`. A page added only to the client gives a 404 when it is loaded again. Roost does the same twice ([roost/lib.finch:32](../../apps/roost/src/lib.finch#L32)).
  - `StaticFiles` cannot be a route for a folder, and says so ([delivery/static_files.finch:27](../../crates/wisp/src/delivery/static_files.finch#L27)): "The standard router has no route for everything below this path". So it has to stand in front of the router.
  - Addresses are written as text: `location: f"/d/{id}"` ([folio/web/api.finch:45](../../apps/folio/src/web/api.finch#L45)) and `redirect(to: "/")` ([starter/pages.finch:44](../../crates/wisp_cli/starter/src/pages.finch#L44)). A handler has no way to the kernel that knows the names, which is probably why `url(for:)` has no users.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`<path:file_path>`, `reverse("name")`](https://docs.djangoproject.com/en/6.0/topics/http/urls/) | Better: rest of the path, links from anywhere. A wrong name fails when it runs |
| Drupal | YAML routes with options | Only parameters were looked up |
| Laravel | [`Route::fallback(…)`](https://laravel.com/docs/13.x/routing#fallback-routes), [`Route::domain('{account}.example.com')`](https://laravel.com/docs/13.x/routing#route-group-subdomain-routing) | Better: fallback, subdomains, one-line redirects |
| Rails | routes with constraints | Not looked up |
| Spring | `@GetMapping` | Not looked up |
| Ktor | [`get("/user/{param...}")`](https://ktor.io/docs/server-routing.html) and [`singlePageApplication { }`](https://ktor.io/docs/server-serving-spa.html) | Best here: rest of the path, and an answer for client-side routes |
| Phoenix | [`~p"/posts/#{post}"`](https://phoenix.hexdocs.pm/Phoenix.VerifiedRoutes.html) | Best for links: the compiler warns if no route fits |

- **What THEIR users work around.**
  - Addresses in the browser's code: [Ziggy](https://github.com/tighten/ziggy) for Laravel, [django-js-reverse](https://github.com/BITSOLVER/django-js-reverse) and [django-js-routes](https://github.com/ellmetha/django-js-routes) for Django. Two lessons. A list of routes tells strangers about admin pages, so these packages have filters. And inline scripts do not go with a strict content policy, which django-js-reverse warns about.
  - Phoenix replaced generated helper functions by checked paths. That needs a macro, which Finch has not. Ktor's way needs only a type.
- **Verdict. Add, in `wisp`, M.** RFC **"Routes for the rest of a path, and links to them"**. It must solve:
  - `{path...}` as the last segment, one or more segments, decoded one by one. A word and a plain parameter win over it. `Signpost` goes back already when a branch fails, so the search changes little.
  - Whether "everything else" may answer below `/api`. It must not, or a mistyped API address gets an HTML page with 200.
  - `StaticFiles` as a route, so that the group's middleware covers it.
  - 405 stays 405 when only the rest-route has another method.
  - Links from a handler. Try first a value for a route with a typed parameter, `let bird = wisp.Path1<Uuid>("/birds/{id}")`, which both registers and makes links. If it is not simpler than `f"/d/{id}"`, leave it out and drop `url(for:)` from the examples.
  - `req.segment` and `uuidParam`.
- Leave out: subdomains (no user, and a proxy or `TrustedHosts` can part them), regular expressions (they end the check for collisions), versions (a `group("/v1")` is enough).

## Replies, streaming and downloads

- **What it does today.** `Reply` is `Result<http.Response, Abort>`, and a response holds its whole body ([response.finch:9](../../crates/wisp/src/response.finch#L9)). There are `json`, `created`, `text`, `html`, `noContent`, `redirect` and cookies. `Kernel` implements `handle` and `upgrade` ([kernel.finch:142](../../crates/wisp/src/kernel.finch#L142)) but not `begin` or `refused`, so no `http.Answer` can get out.
- **How its users use it.** Folio calls `wisp.json` 21 times, `wisp.html` 8 times and builds `http.Response.bytes` 5 times. Roost calls `json` 6 times. The starter uses `html`, `json` and `redirect` once each.
- **Their workarounds.**
  - All 5 uses of `Response.bytes` exist because no helper takes a type for the content: CSS and JavaScript ([folio/lib.finch:84](../../apps/folio/src/lib.finch#L84), [folio/lib.finch:107](../../apps/folio/src/lib.finch#L107)), metrics ([folio/serving.finch:106](../../apps/folio/src/serving.finch#L106)), pictures and exports ([folio/web/content_api.finch:41](../../apps/folio/src/web/content_api.finch#L41), [folio/web/content_api.finch:60](../../apps/folio/src/web/content_api.finch#L60)).
  - Folio wrote the header for downloads, 4 lines ([folio/exports/export.finch:205](../../apps/folio/src/exports/export.finch#L205)). It puts the name between quotes and does not escape a quote or a backslash itself. No harm comes of it, because `fileName` takes both out of titles before ([folio/exports/export.finch:180](../../apps/folio/src/exports/export.finch#L180)). Whoever copies only the 4 lines gets a wrong header.
  - An export is built whole in memory. For documents of this size that is fine.
  - Nobody here needs server-sent events, since both apps use WebSockets. That gap comes from the comparison and not from pain.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`StreamingHttpResponse(rows())`](https://docs.djangoproject.com/en/6.0/ref/request-response/#streaminghttpresponse-objects), `FileResponse(f, as_attachment=True)` | Better: both exist. Worse: under WSGI a stream takes a whole worker |
| Drupal | not looked up | |
| Laravel | [`response()->download($path, $name)`](https://laravel.com/docs/13.x/responses#file-downloads), [`->eventStream(fn)`](https://laravel.com/docs/13.x/responses#event-streams), `streamJson` | Best set of helpers |
| Rails | [`send_data data, filename: "a.pdf"`](https://api.rubyonrails.org/classes/ActionController/DataStreaming.html) | Better: attachment is the default, and the type comes from the name |
| Spring | `SseEmitter` | Trouble when clients leave, see below |
| Ktor | [`sse("/events") { heartbeat { … } }`](https://ktor.io/docs/server-server-sent-events.html) | Good, and `Compression` skips it. Heartbeats must be asked for |
| Phoenix | chunked replies | Not looked up |

- **What THEIR users work around.** Streaming was added later in all of these, and middleware written for whole bodies broke it:
  - **Rack's `ETag` collected the whole stream.** [Rack issue 1619](https://github.com/rack/rack/issues/1619) has 88 comments. Rails [still tells people](https://api.rubyonrails.org/classes/ActionController/Live.html) to set `Last-Modified` or `ETag`, or to remove that middleware.
  - **Django's gzip held streams back.** [Ticket 36293](https://code.djangoproject.com/ticket/36293) was fixed only in March 2026. Django's documentation says that many middleware "can't function normally" with a stream.
  - **Spring learns late that a client left.** [Callbacks that are not called](https://github.com/spring-projects/spring-framework/issues/21091), [a deadlock between sending and closing](https://github.com/spring-projects/spring-framework/issues/33421). The advice is to send heartbeats by hand.
  - The library already avoids two of these: `Answer.events` sends a comment after 15 seconds of silence and cancels its block when the client leaves.
- **Verdict. Add, in `wisp`, L.** The library needs nothing. RFC **"Answers in pieces: streams, events, files"**. It must solve:
  - Middleware must keep working and must not be able to collect a stream by accident. There is a pattern for this in the code already: a socket's layers are shown a 101 response with headers and no body ([middleware.finch:58](../../crates/wisp/src/middleware.finch#L58)). An answer in pieces can go through the same way, as its status and headers.
  - `ETag`, `Compress` and `Idempotency` need a stated rule each. The first two leave it alone. `Idempotency` refuses such a route at the start.
  - `http.Answer` belongs to one task, and a `Reply` does not. So a separate kind of route (`answer`, `events`) is likely, not a wider `Reply`.
  - `AccessLog` and `Metrics` count when the headers go out. They must say so, or measure the end too.
  - `Kernel.refused`: today a 413, 408 or 431 made by the server is plain text without the request id, the security headers or a line in the log. This part is S and useful by itself.
  - An event stream holds one of the 1,024 places of the server, as a WebSocket does.
  - `Routes.upload` of RFC 0002 needs the same `begin`. Do this one first and shorten 0002 to what is left.
- Too small for an RFC: `wisp.bytes(data, type:)` and `wisp.download(data, named:)` that escape the name themselves, S. The quoting has one right behaviour (RFC 6266), so it could go into the library beside `Answer.file`.

## Errors (`Abort`)

- **What it does today.** `Abort` has a status, a reason, wrong fields and headers ([abort.finch:15](../../crates/wisp/src/abort.finch#L15)). `orAbort()` turns any error that implements `AbortError` into one. `Kernel` renders the last one as JSON or HTML and hides the reasons of a 5xx ([abort.finch:205](../../crates/wisp/src/abort.finch#L205)).
- **How its users use it.** Folio implements `AbortError` 6 times, all in one file of 73 lines ([folio/admission/errors.finch:9](../../apps/folio/src/admission/errors.finch#L9)), and then calls `orAbort()` about 55 times. It makes an `Abort` by hand 34 times. Roost: 6 and 5. Nobody calls `exposingFaults`, not even the starter.
- **Their workarounds.** Almost none: this part works. Two small ones:
  - Roost turns errors into aborts by hand in a `match` ([roost/web/accounts_api.finch:83](../../apps/roost/src/web/accounts_api.finch#L83), [roost/web/rooms_api.finch:32](../../apps/roost/src/web/rooms_api.finch#L32)), because each case needs a field or a status of its own. That is what the design intends.
  - Folio and roost show errors in Elm, so nobody has needed an own HTML page for an error yet. A site made of HTML pages would.
  - A mistake in `wisp` itself: the built-in page has a `style` attribute ([abort.finch:232](../../crates/wisp/src/abort.finch#L232)). `ContentSecurityPolicy.strict()` allows styles only with a nonce ([security/content_security_policy.finch:42](../../crates/wisp/src/security/content_security_policy.finch#L42)), and a nonce does not cover attributes. So under the strict policy, which roost uses, the page should lose its look. Read from the code, not tried.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `404.html` in the templates | Not looked up |
| Drupal | not looked up | |
| Laravel | [`errors/404.blade.php`, `4xx.blade.php`](https://laravel.com/docs/13.x/errors#custom-http-error-pages) | Best: a file with the number as its name |
| Rails | not looked up | |
| Spring | [RFC 9457 `application/problem+json`](https://docs.spring.io/spring-framework/reference/web/webmvc/mvc-ann-rest-exceptions.html) | Better for other people's programs: a standard form |
| Ktor | [`status(NotFound) { call, s -> … }`](https://ktor.io/docs/server-status-pages.html) | Good, short |
| Phoenix | [`render_errors: [formats: [html: ErrorHTML]]`, `debug_errors`](https://phoenix.hexdocs.pm/Phoenix.Endpoint.html) | Good. The debug page can list source code, so it is only for development |

- **What THEIR users work around.**
  - Spring users installed [problem-spring-web](https://github.com/zalando/problem-spring-web) for one common form of errors. It is in maintenance now, because Spring took the idea in.
  - Laravel hides the difference between "tell the visitor" and "tell us": it needs [`report`, `stop`, `dontReport` and `dontReportDuplicates`](https://laravel.com/docs/13.x/errors#reporting-exceptions). In `wisp` the access log writes the reason of a 5xx once ([observe/access_log.finch:61](../../crates/wisp/src/observe/access_log.finch#L61)). Keep it so.
- **Verdict. Improve, in `wisp`, S. No RFC.**
  - `Kernel.showingErrors { req, abort in … }` for the HTML form only, called after the reason of a 5xx was hidden, so that a page cannot show it.
  - Move the look of the built-in page out of the attribute, or leave it plain.
  - Let the starter call `exposingFaults` for local work. Otherwise a new user sees "internal server error" and must find the log.
  - Leave the JSON form. A change to RFC 9457 would break clients and nobody here asked for it.

## Kernel, order of middleware, shutdown and background work

- **What it does today.** `Kernel` checks the table, runs global middleware around everything and stops on signals ([kernel.finch:91](../../crates/wisp/src/kernel.finch#L91)). The first `use` is the outermost. The right order is a sentence in `CLAUDE.md`, and nothing checks it. The library's server stops accepting, waits 5 seconds and then cancels what is left.
- **How its users use it.** Three programs build the same outer layers: `RequestId`, `AccessLog`, perhaps `TrustedProxies`, `SecurityHeaders`, then `Compress`, `ETag`, `StaticFiles` ([folio/lib.finch:50](../../apps/folio/src/lib.finch#L50), [roost/lib.finch:53](../../apps/roost/src/lib.finch#L53), [starter/lib.finch:44](../../crates/wisp_cli/starter/src/lib.finch#L44)). The order is right in all three. The starter leaves out `Compress` and `ETag`.
- **Their workarounds.** All are about work beside the server:
  - Roost starts three tasks and tells them to stop with a counter: `let isOver = Atomic(0)` … `while isOver.read() == 0 { tasks.sleep(milliseconds: 1000) … }` ([roost/main.finch:33](../../apps/roost/src/main.finch#L33), [roost/main.finch:59](../../apps/roost/src/main.finch#L59), [roost/main.finch:74](../../apps/roost/src/main.finch#L74)). So stopping takes up to a second longer, and an hour is counted as 3,600 sleeps. The library has `tasks.Cancellation`, which would do. A third copy of the counter is in [roost/live/talk.finch:127](../../apps/roost/src/live/talk.finch#L127).
  - Folio makes a `Cancellation`, a scope and a task for its `Caretaker` ([folio/main.finch:73](../../apps/folio/src/main.finch#L73)), and `Kernel.serve` has no place for it.
  - Folio repeats the body of `Kernel.serve`, with its signals and error messages, to stop in order: people first, then the links to other servers, with a pause of 200 ms by guess ([folio/serving.finch:71](../../apps/folio/src/serving.finch#L71) to 88).
  - Both apps make `if let proxies { … } else { … }` in the middle of the chain, since a layer cannot be optional ([folio/lib.finch:51](../../apps/folio/src/lib.finch#L51), [roost/lib.finch:54](../../apps/roost/src/lib.finch#L54)).
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | a list `MIDDLEWARE` | Order is by hand too. Shutdown belongs to the server, not looked up |
| Drupal | not looked up | |
| Laravel | groups with a priority; [Octane](https://laravel.com/docs/13.x/octane) for a lasting process | Work goes to other processes |
| Rails | not looked up | |
| Spring | [web server stops in the earliest phase](https://docs.spring.io/spring-boot/reference/web/graceful-shutdown.html) of its lifecycle | Best: a stated order. Worse: phases are numbers |
| Ktor | [`monitor.subscribe(ApplicationStopped) { … }`](https://ktor.io/docs/server-events.html) | Only an event. Starting and stopping are apart |
| Phoenix | supervision tree, [`drainer:` for sockets](https://phoenix.hexdocs.pm/Phoenix.Endpoint.html) | Best for sockets: they are sent away in batches |

- **What THEIR users work around.**
  - Scheduled work at shutdown was forgotten in Spring: ["Graceful shutdown for @Scheduled tasks quits instantly"](https://github.com/spring-projects/spring-boot/issues/30556), and a [connection pool that closed before the requests ended](https://github.com/spring-projects/spring-boot/issues/20935). So the order must be stated: requests, then background work, then what both use.
  - [ShedLock](https://github.com/lukas-krecan/ShedLock) lets only one server do a scheduled task. `wisp_queue` has its timetable for that, so background tasks here should be for one server's own chores.
  - Octane has to warn about [state that outlives a request](https://laravel.com/docs/13.x/octane#dependency-injection-and-octane). Values and `Send` make that hard in Finch.
- **Verdict. Add, in `wisp`, M.** RFC **"Work beside the server, and how it all stops"**. It must solve:
  - `kernel.alongside("sweep") { stop in … }` with a `tasks.Cancellation`. It is cancelled after the last request ended.
  - What happens when such a task ends early or cannot start. Stop the server and say which one it was; do not start it again in silence.
  - A second listener with its own kernel, for metrics and other nodes, that stops after the first.
  - Readiness turns false some seconds before the listener closes (see Health).
  - `every(hours:)` for the simplest chore, or a line that says to use `wisp_queue`.
- Too small for an RFC, S: `use(optional)` that accepts nil. Also a check in `Kernel.new` for the two orders that are always wrong, `ETag` outside `Compress` and `SecurityHeaders` inside either. A layer has a name already, so the check needs little, but `Kernel.use` gives no `Result`. A finished stack (`wisp.usualLayers()`) would hide the order, so leave it out.

## Rate limits, load limits, idempotency

- **What it does today.** `RateLimit` is middleware with a token bucket and the headers of the IETF draft ([traffic/rate_limit.finch:79](../../crates/wisp/src/traffic/rate_limit.finch#L79)). `Throttle` is an actor for use inside handlers, with a fixed window ([traffic/guards.finch:36](../../crates/wisp/src/traffic/guards.finch#L36)). There are `ConcurrencyLimit`, `Timeout`, `BodyLimit`, `Maintenance` and `Idempotency`. All counts are in one process.
- **How its users use it.** Roost uses `RateLimit` once ([roost/web/routes.finch:8](../../apps/roost/src/web/routes.finch#L8)) and `Throttle` once for passwords. Folio makes `Throttle` 11 times and never uses `RateLimit`. `BodyLimit` is used twice. **Nobody uses `Idempotency`, `ConcurrencyLimit`, `Timeout` or `Maintenance`.**
- **Their workarounds.** Folio's `limits.finch` has 97 lines ([folio/web/limits.finch:1](../../apps/folio/src/web/limits.finch#L1)):
  - Every use needs the time: `self.lettersBy.use(person.id, now: model.now())?`, about a dozen times. `RateLimit` has a clock inside, `Throttle` has not.
  - `PerClient`, 20 lines, is two throttles for known and unknown addresses ([folio/web/limits.finch:11](../../apps/folio/src/web/limits.finch#L11)). `RateLimit` does this by itself, but only as middleware.
  - Several limits for one action are written one after another ([folio/web/limits.finch:88](../../apps/folio/src/web/limits.finch#L88)). If the third refuses, the first two have been charged. That is a small mistake: whoever is refused for one address also loses allowance for others.
  - Success gives the allowance back with `reset` ([folio/web/limits.finch:81](../../apps/folio/src/web/limits.finch#L81)). `RateLimit` cannot do that.
  - Windows are written in milliseconds with two constants, `minutes = 60_000`.
  - Roost limits sockets: at most 10 open pages for each account, 25 lines ([roost/live/hall.finch:62](../../apps/roost/src/live/hall.finch#L62)), and messages for each second, 18 lines ([roost/live/talk.finch:76](../../apps/roost/src/live/talk.finch#L76)). `ConcurrencyLimit` says that it does not count an open socket ([traffic/load_limits.finch:11](../../crates/wisp/src/traffic/load_limits.finch#L11)), and it has no key.
  - Folio's file says "Each server counts for itself" ([folio/web/limits.finch:2](../../apps/folio/src/web/limits.finch#L2)). With three servers a stranger has three times as many guesses.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | nothing for general use was found in what was read | People add django-ratelimit |
| Drupal | flood control for sign-in, in the core | No page to change it or to let somebody in again |
| Laravel | [`[Limit::perMinute(500), Limit::perMinute(3)->by($email)]`](https://laravel.com/docs/13.x/routing#multiple-rate-limits), [`->after(fn ($r) => $r->status() === 404)`](https://laravel.com/docs/13.x/routing#response-base-rate-limiting) | Best: several limits at once, and only some answers count |
| Rails | [`rate_limit to: 10, within: 3.minutes`](https://api.rubyonrails.org/classes/ActionController/RateLimiting/ClassMethods.html) | One line. Counts are in the cache, so servers share them |
| Spring | not looked up in the core | People add Bucket4j |
| Ktor | [`rateLimit(RateLimitName("protected")) { … }`, `requestWeight`](https://ktor.io/docs/server-rate-limit.html) | Token bucket as ours, and a request may cost more than one |
| Phoenix | none in what was read | People add Hammer |

- **What THEIR users work around.**
  - [rack-attack](https://github.com/rack/rack-attack), [django-ratelimit](https://django-ratelimit.readthedocs.io/en/stable/security.html), [Bucket4j](https://github.com/bucket4j/bucket4j) and [Hammer](https://github.com/ExHammer/hammer) all offer shared counts. rack-attack says that counts in memory are "mostly ineffective" with several processes. One Finch process uses all processors, so this hurts later here.
  - **The shared store can fail.** In [rack-attack issue 511](https://github.com/rack/rack-attack/issues/511), open since 2020, a full Redis takes the whole site down. A shared limit must say what happens then.
  - **A window that moves.** Rails' counter got a new end with each request, so [people were refused below the limit](https://github.com/rails/rails/issues/55305).
  - **The visitor's address.** django-ratelimit refuses to handle proxies and warns of forged headers. Drupal blocks [the proxy itself](https://www.drupal.org/docs/getting-started/installing-drupal/using-a-load-balancer-or-reverse-proxy) if it is not set up. `clientIp()` and `TrustedProxies` already solve this better.
  - **Timeouts.** [rack-timeout](https://github.com/zombocom/rack-timeout/blob/main/doc/risks.md) warns that it can leave the program "in an inconsistent state". Ours ends at the next wait and runs the cleanup.
  - **Idempotency.** Many small packages exist for Laravel (for example [oncegate](https://packagist.org/packages/mohamedhekal/oncegate)) and [idempo](https://github.com/julik/idempo) for Rack. They keep replies in Redis or a database, which ours cannot.
- **Verdict. Improve, in `wisp`, M.** RFC **"One allowance for middleware and handlers"**. It must solve:
  - One type instead of two: a limit with a name, a clock and a key, usable by a layer and by `limit.spend(key)?` in a handler. Windows as `Duration`.
  - Several limits in one step: all are charged, or none.
  - Give back after success, and count only some answers.
  - Holding places by key for as long as something lasts, for sockets.
  - A trait for where counts are kept, with memory as the only one at first. The RFC has to say what a store that does not answer means. Building one for a database can wait for a user.
  - Whether `Idempotency` can keep its replies through the same kind of trait.
- `RecentMap` ([traffic/recent_map.finch:8](../../crates/wisp/src/traffic/recent_map.finch#L8)) looks like `sync.Cache`, but `Cache` only loads and forgets; it cannot change a value in place. So the library has no replacement for it yet. Do not force it.

## Static files and assets

- **What it does today.** `StaticFiles` is middleware for one folder. It is careful with paths and links. It reads the file twice and hashes it on each request ([delivery/static_files.finch:58](../../crates/wisp/src/delivery/static_files.finch#L58), [delivery/static_files.finch:149](../../crates/wisp/src/delivery/static_files.finch#L149)), answers ranges, and sends no `Cache-Control`.
- **How its users use it.** Roost at `/assets` ([roost/lib.finch:24](../../apps/roost/src/lib.finch#L24)), the starter at `/public` ([starter/lib.finch:35](../../crates/wisp_cli/starter/src/lib.finch#L35)). Folio does not use it.
- **Their workarounds.**
  - Folio reads 5 files at the start and gives 4 of them a route of their own, about 25 lines ([folio/lib.finch:22](../../apps/folio/src/lib.finch#L22)). Its reasons are not written down. One of them must be the digest over all files that its worker needs ([folio/lib.finch:69](../../apps/folio/src/lib.finch#L69)).
  - None of the pages names files by their contents: `/assets/elm.js`, `/public/app.css`. Without `Cache-Control` browsers follow their own rules, so after an update a page may use an old script for a while. That is a guess; no such report was found.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`styles.55e7cbb9ba48.css` by `ManifestStaticFilesStorage`](https://docs.djangoproject.com/en/6.0/ref/contrib/staticfiles/) | Better: names by contents, CSS rewritten, an unknown name is an error. Worse: a build step |
| Drupal | not looked up | |
| Laravel | [`@vite('resources/js/app.js')`](https://laravel.com/docs/13.x/vite) | Good, needs Node |
| Rails | [Propshaft](https://guides.rubyonrails.org/asset_pipeline.html), a manifest | Better: names. Worse: far-off expiry must be set in the web server |
| Spring | not looked up | |
| Ktor | [`staticFiles(…) { preCompressed(…); cacheControl { … } }`](https://ktor.io/docs/server-static-content.html) | Better: files compressed ahead, headers for each file |
| Phoenix | [`mix phx.digest`, `static_path`](https://phoenix.hexdocs.pm/Phoenix.Endpoint.html), then [`?vsn=` gets a long expiry](https://hexdocs.pm/plug/Plug.Static.html) | Good. A build step |

- **What THEIR users work around.**
  - [WhiteNoise](https://whitenoise.readthedocs.io/en/stable/) exists because Django does not serve files in production. It finds all files and works out their headers at the start; a request is then a look into a dictionary, and the system sends the file. This is the design to take.
  - [Thruster](https://github.com/basecamp/thruster) stands in front of Rails for the same reasons: caching, compression, `X-Sendfile`, HTTP/2.
- **Verdict. Improve, in `wisp`, M.** RFC **"Assets that browsers may keep"**. It must solve:
  - Find and hash all files once at the start. No build step.
  - `assets.url("app.css")?` gives `/public/app.css?v=3f9a…` or a name with the digest. An unknown name is an error at the start if possible.
  - Such an address gets `CacheControl.immutable()`, any other `no-cache` with a tag. A digest that does not match the file must not be kept for a year: this happens during an update with two versions running.
  - Page files that are no templates, as in both apps: fill in the names in `index.html` when it is read. References inside CSS and scripts: say no at first.
  - Send with `http.Answer.file` and `io.SharedFile`, which the library has. So this comes after "Answers in pieces". Files compressed ahead can follow.
  - During development a changed file must be seen without a restart.

## Caching, `ETag`, compression

- **What it does today.** `CacheControl` sets who may keep a reply and makes a public one private if it belongs to a person ([delivery/cache_control.finch:16](../../crates/wisp/src/delivery/cache_control.finch#L16)). `ETag` hashes a finished body and answers 304 ([delivery/conditional.finch:16](../../crates/wisp/src/delivery/conditional.finch#L16)). `Compress` does gzip and deflate. There is no cache of replies or values in `wisp`; the library has `sync.Cache`.
- **How its users use it.** Both apps use `Compress` and `ETag` globally and `noStore` for the API. `sync.Cache` is not used in this repository.
- **Their workarounds.**
  - Folio sets `Cache-Control` and `ETag` by hand for pictures, whose name is their hash ([folio/web/content_api.finch:45](../../apps/folio/src/web/content_api.finch#L45)). By then the picture has been read from the disk, also for a 304.
  - None for compression.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`@condition(etag_func=…)`](https://docs.djangoproject.com/en/6.0/topics/conditional-view-processing/) | Best: 304 before the work, and 412 for `If-Match` on writes |
| Drupal | page cache in the core | Not looked up |
| Laravel | nothing for this was looked up in the core | People add a package |
| Rails | [`fresh_when(@article)`, `if stale?(@article)`](https://api.rubyonrails.org/classes/ActionController/ConditionalGet.html) | Good: one line |
| Spring, Ktor, Phoenix | not looked up | |

- **What THEIR users work around.**
  - [laravel-responsecache](https://github.com/spatie/laravel-responsecache) keeps whole pages, by default every successful text reply to a GET, for a week. That is quick to install, and easy to get wrong where a page depends on the visitor (the second half is our judgement).
  - Compression and streams: see Rack and Django above.
  - Thruster has a switch to [leave signed-in requests uncompressed](https://github.com/basecamp/thruster), against the attack that `Compress` describes. Ours has `uncompressed(reply)`, which must be remembered for each reply.
- **Verdict. Improve, in `wisp`, S. No RFC.**
  - `req.unlessHeld(version) { … }`: 304 without running the block if the browser has that version. And `req.requireHeld(version)?`: 412 for a write that is based on an older one, with 428 as an option if the header is missing. The comparison of tags exists already in `conditional.finch`.
  - Leave out a cache of pages. `sync.Cache` around the expensive value is clearer.
  - Brotli or zstd would belong in the library's `compress`. Nobody has asked, and no measurement was made.
  - RFC 0004: mark it as done in the library.

## Request ids, access log, metrics, tracing

- **What it does today.** `RequestId` keeps or makes an id ([observe/request_id.finch:14](../../crates/wisp/src/observe/request_id.finch#L14)). `AccessLog` writes one line for each request with route, time and user. `Metrics` counts requests by route pattern in Prometheus' format ([observe/metrics.finch:68](../../crates/wisp/src/observe/metrics.finch#L68)). `ServerTiming` shows parts measured with `req.timed`. There are no traces. The library has `trace`, with spans, sampling and `traceparent`, but only sends to memory or as lines of JSON.
- **How its users use it.** All three programs use `RequestId` and `AccessLog`. **Nobody uses `Metrics`, `ServerTiming` or `timed`**, though folio serves a `/metrics` page of its own.
- **Their workarounds.**
  - `wisp_cluster` writes Prometheus' format by hand, 15 lines with its own escaping ([wisp_cluster/peers.finch:79](../../crates/wisp_cluster/src/peers.finch#L79)). It forgets line breaks in a label, which `Metrics` handles ([observe/metrics.finch:163](../../crates/wisp/src/observe/metrics.finch#L163)). A peer's address comes from the settings, so this is harmless.
  - Folio then builds the page around it with the right content type ([folio/serving.finch:104](../../apps/folio/src/serving.finch#L104)). Its page has no numbers about requests, since the two cannot be joined.
  - Roost counts lost packets and can only log them ([roost/main.finch:54](../../apps/roost/src/main.finch#L54)).
  - There are five loggers in the repository (`http`, `mail`, `cluster`, `chores`, `media`), all made with `log.consoleLogger(target:)` where they are used. Only `http` has the request's id. The library's `Logger.withContext(tasks.Scoped<[Attr]>)` does exactly this, and nobody uses it. Handlers in both apps log nothing at all.
  - `AccessLog.to(log.jsonLogger(…))` can write JSON, but the cluster's logger cannot be replaced ([wisp_cluster/cluster.finch:182](../../crates/wisp_cluster/src/cluster.finch#L182)).
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | not looked up | People add django-prometheus |
| Drupal | not looked up | |
| Laravel | [`Context::add('trace_id', …)`](https://laravel.com/docs/13.x/context) | Best for logs: on every line, and also in the jobs that the request started |
| Rails | [`logger.tagged("BCX") { … }`](https://guides.rubyonrails.org/debugging_rails_applications.html#tagged-logging) | Good |
| Spring | [`Gauge.builder("queueSize", queue::size).register(registry)`](https://docs.spring.io/spring-boot/reference/actuator/metrics.html) | Best for metrics: also the program, the pool and outgoing requests |
| Ktor | [`callIdMdc("call-id")`](https://ktor.io/docs/server-call-id.html), [Micrometer](https://ktor.io/docs/server-metrics-micrometer.html), [OpenTelemetry](https://ktor.io/docs/server-opentelemetry.html) | Good, each a plugin |
| Phoenix | [`:telemetry` events, `summary("…", tags: [:route])`](https://hexdocs.pm/phoenix/telemetry.html) | Libraries send events and the program chooses what to count |

- **What THEIR users work around.**
  - **Too many lines.** [lograge](https://github.com/roidrage/lograge) for Rails and [Logster](https://github.com/navinpeiris/logster) for Phoenix make one line of several. `AccessLog` begins there.
  - **Metrics need a package nearly everywhere:** [prometheus_exporter](https://github.com/discourse/prometheus_exporter) for Ruby and [django-prometheus](https://github.com/django-commons/django-prometheus/blob/master/documentation/exports.md) must join the numbers of several processes. Finch has one process. [PromEx](https://github.com/akoutmos/prom_ex) for Phoenix adds dashboards too.
  - **Labels without a bound.** [Micrometer issue 4971](https://github.com/micrometer-metrics/micrometer/issues/4971) is a leak that came from the very filter meant to stop it. So the bound must be in the metric itself.
  - [Logbook](https://github.com/zalando/logbook) logs whole requests and then needs filters for passwords. Do not go there.
  - OpenTelemetry says that [`http.route` must have few values](https://opentelemetry.io/docs/specs/semconv/http/http-spans/) and be the pattern. `facts().route` is that.
- **Verdict. Two RFCs.**
  - **"Numbers of your own", in `wisp`, M.** A program makes counters, gauges and histograms from one value, never a global one: `let lost = metrics.counter("lost_packets", "…")`. Labels are declared with their names, and each metric has a most number of series; the rest is counted as `other`. A gauge may be a closure that is asked when the page is read. `wisp_cluster` must be able to add its lines without depending on `wisp`, so either it returns plain values, or the format moves into a small package. The format has one right behaviour and other programs want it, so the library is a possible home.
  - **"From one request to all it caused", in both, M.** First the id on each log line: `RequestId` binds a `tasks.Scoped`, and `wisp.log("birds")` or `logger.withContext(…)` reads it. This alone is S and can go ahead. Open question: whether a job of `wisp_queue` carries the id. Then traces: reading `traceparent` and one span for each request is S in `wisp`. Sending them to a collector (OTLP) belongs in the library's `trace`, and so do spans of `sql` and of the `http` client.

## Health

- **What it does today.** `Health` adds `/livez`, which never depends on anything, and `/readyz` with named checks that run at the same time and have a time limit ([observe/health.finch:31](../../crates/wisp/src/observe/health.finch#L31)). Reasons are hidden unless asked for.
- **How its users use it.** Roost and the starter attach it. Folio attaches it, with two checks, only to the address for other servers ([folio/serving.finch:94](../../apps/folio/src/serving.finch#L94)), so a folio that runs alone has no health page. Roost and the starter add none, so their `/readyz` is always 200.
- **Their workarounds.** None in code. But the starter has a database and does not check it.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Laravel | [`health: '/up'`](https://laravel.com/docs/13.x/deployment#the-health-route) | Only one kind: started or not |
| Spring | [liveness and readiness groups](https://docs.spring.io/spring-boot/reference/actuator/endpoints.html) | As ours, and readiness changes by itself when stopping begins |
| Django, Drupal, Rails, Ktor, Phoenix | not looked up | |

- **What THEIR users work around.**
  - [django-health-check](https://github.com/codingjoe/django-health-check) and [laravel-health](https://spatie.be/docs/laravel-health/v1/introduction) bring ready checks: database, disk, queue, schedule.
  - **Stopping.** In Spring the probes [cannot be reached as soon as shutdown begins](https://github.com/spring-projects/spring-boot/issues/24617). Its documentation says to [sleep in a `preStop` hook](https://docs.spring.io/spring-boot/how-to/deployment/cloud.html). `wisp` has the same gap: the listener closes first, so `/readyz` can never say "stopping".
- **Verdict. Improve, in `wisp`, S.** Put "ready turns false, and the listener closes some seconds later" into the RFC on stopping. The default must be zero seconds, or every restart during development waits. Too small for an RFC: the starter checks its database.

## WebSockets, `Outbox` and realtime

- **What it does today.** `Routes.socket` runs the group's middleware on the opening request ([routes.finch:84](../../crates/wisp/src/routes.finch#L84)). The library's `websocket.accept` checks the origin, sends pings every 30 seconds and closes with 1001 when the server stops. `Outbox` stands between many senders and one slow reader ([outbox.finch:6](../../crates/wisp/src/outbox.finch#L6)). There are no topics, no list of who is there and no broadcast. `wisp_cluster` moves saved entries between nodes, and its `Roster` moves small values that are never saved.
- **How its users use it.** Folio has 2 sockets, one for people and one for nodes. Roost has 1. Each app has one `Outbox` for each page, and about 25 places that push to it. Folio uses the `Roster` for people on other servers ([folio/live/document_sync.finch:370](../../apps/folio/src/live/document_sync.finch#L370), [folio/live/node.finch:72](../../apps/folio/src/live/node.finch#L72)). Roost runs on one server.
- **Their workarounds.** This is where both apps wrote the most:
  - **The same writer twice.** `deliver` is 14 lines in [folio/live/session.finch:80](../../apps/folio/src/live/session.finch#L80) and 9 in [roost/live/talk.finch:219](../../apps/roost/src/live/talk.finch#L219): wait for a batch, encode, send, stop on an error, close at the end. Both have the same weak place: `guard let text = json.encode(message).ok() else { continue }` drops a message that cannot be encoded, and nobody hears of it.
  - **The same `refuse` twice**, with `.unwrapOr("")` for the same case ([folio/live/session.finch:94](../../apps/folio/src/live/session.finch#L94), [roost/live/talk.finch:229](../../apps/roost/src/live/talk.finch#L229)).
  - **The same reader twice:** take a text, check its size, decode, close if it makes no sense ([folio/live/session.finch:56](../../apps/folio/src/live/session.finch#L56), [roost/live/talk.finch:198](../../apps/roost/src/live/talk.finch#L198)). Roost limits the time for the first message ([roost/live/talk.finch:39](../../apps/roost/src/live/talk.finch#L39)); folio does not, so a silent page keeps its place as long as it answers pings.
  - **The same order at the end twice:** leave, close the outbox, wait for the writer.
  - **Tell everybody:** a loop over the seats in each app ([roost/live/room.finch:357](../../apps/roost/src/live/room.finch#L357), [folio/live/document.finch:336](../../apps/folio/src/live/document.finch#L336)).
  - **A session that ends while the socket is open.** Roost asks the database every 5 seconds for each page, 14 lines ([roost/live/talk.finch:205](../../apps/roost/src/live/talk.finch#L205)). Folio looks for all open documents of an account ([folio/live/library.finch:25](../../apps/folio/src/live/library.finch#L25)) and asks again after joining, against a race ([folio/live/session.finch:41](../../apps/folio/src/live/session.finch#L41)). A new user of `wisp` will probably miss this: the guard runs only when the socket opens.
  - Limits on sockets and messages in roost, see above.
- **The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | with [Channels](https://channels.readthedocs.io/en/latest/topics/channel_layers.html): `group_send("room", {…})` | An extra package, and Redis for more than one process |
| Drupal | not looked up | |
| Laravel | [`broadcast(new OrderShipped($o))->toOthers()`](https://laravel.com/docs/13.x/broadcasting), presence channels; [Reverb](https://laravel.com/docs/13.x/reverb) | Short. A second server process, Redis to grow |
| Rails | [`ActionCable.server.broadcast("chat", …)`](https://guides.rubyonrails.org/action_cable_overview.html) | Short. Through the database by default ([Solid Cable](https://github.com/rails/solid_cable)) |
| Spring | not looked up | |
| Ktor | [`receiveDeserialized<Customer>()`, `sendSerialized(…)`](https://ktor.io/docs/server-websocket-serialization.html) | Closest to what is missing here: typed messages, nothing more |
| Phoenix | [`broadcast!(socket, "new_msg", …)`](https://phoenix.hexdocs.pm/channels.html), [`Presence.track`](https://phoenix.hexdocs.pm/presence.html), [`broadcast("users_socket:7", "disconnect", %{})`](https://phoenix.hexdocs.pm/Phoenix.Socket.html) | Best: also across servers without another program, and one line ends all sockets of a user |

- **What THEIR users work around.**
  - **Messages that are lost.** Phoenix says "at-most-once" and [advises a `last_seen_id`](https://phoenix.hexdocs.pm/channels.html). For Action Cable people buy or install AnyCable, whose [reliable streams](https://docs.anycable.io/guides/reliable_streams) keep a short history to ask for again. Folio's versions solve this for documents. A topic in `wisp` should not pretend to.
  - **Goodbyes that never come.** Channels: [`disconnect` is not called](https://github.com/django/channels/issues/1466), open since 2020, and groups expire for that reason. With us the reader is a function that returns, so what follows it runs. Presence must hang on that and never on a message.
  - **Another program to run.** Channels says "Do Not Use In Production" about memory. Phoenix needs nodes that find each other, often with [libcluster](https://github.com/bitwalker/libcluster). `wisp_cluster` wants every node listed on every node, which is enough for a few.
  - **Phones that wake up.** [Phoenix issue 6149](https://github.com/phoenixframework/phoenix/issues/6149) and [an older one](https://github.com/phoenixframework/phoenix/issues/3161): the client does not come back. That is work for a client library, which `wisp` has not.
- **Verdict. Add, in `wisp`, M.** RFC **"Conversations over a socket"**. It must solve:
  - `wisp.converse(req, hello: within, …) { talk in … }` or something like it: typed messages in both directions, a size limit, a time for the first message, one writer over an `Outbox`, and the right order at the end. A message that cannot be encoded ends the conversation and is logged.
  - A guard that goes on: `whileTrue(every:) { … }`, or a value that a sign-out can ring. `wisp.auth` should be able to end the sockets of a user.
  - A limit on messages, and on open sockets by key (with the RFC on allowances).
  - `Hub<Topic, Message>`: join, leave when the block ends, tell all, tell all but one, who is here. On one server at first. It must be small enough that folio's and roost's actors, which decide in one turn who hears what, could do without it.
  - Say plainly what it does not promise: a message sent while a page is away is gone.
- **Across servers: leave for now.** Only one app needs it, and its `Roster` works. A later `Hub` could take a relay as a trait. `wisp_cluster` as it is suits presence, but it moves only the latest value for each key, so it is no way to send every message.

## Gaps, in order

The order is by pain in our own code first, then by what the others show.

1. **"Conversations over a socket"**, `wisp`, M. Two apps wrote the same code, with the same weak places.
2. **"Answers in pieces: streams, events, files"**, `wisp`, L. The library is ready. Comes before RFC 0002 and before assets. `Kernel.refused` can go first.
3. **"Work beside the server, and how it all stops"**, `wisp`, M. With readiness during the stop.
4. **"One allowance for middleware and handlers"**, `wisp`, M. With places held by key.
5. **"Routes for the rest of a path, and links to them"**, `wisp`, M. With `req.segment` and `uuidParam`.
6. **"Numbers of your own"**, `wisp`, or the library for the format, M.
7. **"Assets that browsers may keep"**, `wisp`, M, after 2 and 5.
8. **"From one request to all it caused"**, M. The id in log lines is `wisp` and can go ahead; sending traces is the library.

Too small for an RFC, all S and in `wisp`: a hook for HTML error pages; the look of the built-in error page under a strict policy; `wisp.bytes` and `wisp.download`; `unlessHeld` and `requireHeld` (304 and 412 before the work); an optional layer; a check of two wrong orders; in the starter, `exposingFaults` for local work and a check of the database; notes in RFC 0002 and 0004 that the library has moved.

Leave alone: `Abort`, `orAbort`, `ServerTiming`, `Maintenance`, `Timeout`, `ConcurrencyLimit`, loading rows from the route, subdomains, regular expressions in routes, a cache of whole pages.

## Not verified

- Nothing was run. The lost look of the error page, the cost of hashing files and the behaviour of old scripts after an update are conclusions from the code.
- Cells that say "not looked up" are not claims that the framework lacks something. Drupal was looked at least: its documentation could be read only in part, and the cells about flood control and parameters rest on summaries of a search.
- No numbers of downloads were collected, so "people add" means that the package exists for this purpose and is known, not how many use it.
- Rack 1619, Django 36293 and the issues of Spring and Micrometer cited here are closed. Phoenix 6149 and 3161 are closed too. rack-attack 511 and Channels 1466 were open.
- Laravel's pages were read from the source of the documentation for version 13. The anchors of links were not opened one by one.
- Whether a message can really fail to encode in folio or roost was not examined. The code would hide it.

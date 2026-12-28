# RFC 0011: Answers in pieces

**Status:** Accepted on 24 December 2026. **Implemented.** The gauge of open replies comes with [RFC 0016](0016-watching-a-program.md). *Today* describes `wisp` at `90d5b11` and the Finch installed on 24 December 2026. The design ran as a [prototype](#what-was-checked) in a copy of this repository. Examples marked `ignore` show the proposed syntax.

**Moved since:** `wisp.asDownload` is `delivery.asDownload` now.

## Summary

A `Reply` holds a whole `http.Response`, and `Kernel` is called when the whole body of a request has arrived. So `wisp` can send no streams, no events and no large files, and it can refuse nobody early. Finch can do all of this since December. This RFC lets it through:

1. **`Reply` becomes `Result<http.Answer, Abort>`.** There is one kind of reply, whole or in pieces.
2. **`Kernel` begins when the headers are there.** Layers run first, and the body is read when a layer or the handler needs it.
3. **`StaticFiles` sends large files from the disk.**

```finch,ignore
.get("/birds.csv") { _ in
    wisp.asDownload(.ok(http.Answer.stream(contentType: "text/csv") { out in writeBirds(out) }), named: "Birds 2026.csv")
}
```

Handlers that use `wisp.json`, `html` and the like do not change.

## Motivation

**A large file is read twice and hashed for each request.** `StaticFiles` measures the file, reads it whole and makes the tag from all of it ([static_files.finch:59](../src/delivery/static_files.finch#L59), [149](../src/delivery/static_files.finch#L149)). For a file of 50 MB on an M1 Mac mini:

| | Today | Prototype |
| --- | --- | --- |
| Memory of the server, 15 requests one after the other | 862 MB | 11 MB |
| 16 requests at once | 1,428 MB | 16 MB |
| "Has it changed?", answered with 304 | 47 ms | 0.4 ms |
| 1,000 bytes out of the middle | 47 ms | 0.5 ms |
| The whole file | 541 ms | 577 ms |

**The server's own refusals look foreign.** A body that is too large gets this, without an error page, a request id, security headers or a line in the log:

```text
HTTP/1.1 413 Content Too Large
Content-Type: text/plain; charset=utf-8

413 Content Too Large
```

**Strangers are asked last.** A guard runs after the body has arrived. A `POST` of 1 GB to a guarded route is answered with 413, not 401. `BodyLimit` says itself that it does not protect the connection ([load_limits.finch:83](../src/traffic/load_limits.finch#L83)). Folio and roost use it all the same, since there is nothing else.

**Downloads are written by hand.** Folio has its own `Content-Disposition` ([export.finch:205](../../../apps/folio/src/exports/export.finch#L205)). It does not escape quotes, and is safe only because another function removes them first.

Neither application needs events, since both use WebSockets. That part comes from [the comparison](../../../docs/comparison/web.md).

## Guide-level explanation

### A long reply

`http.Answer.stream` runs its block while the client reads. A write waits for the client, so memory stays level.

- **The block runs after your handler and all layers have returned.** Open in the block what the block needs. A file lent by `io.withFile` around the reply is closed by then, and the client gets a 500.
- **Check first, then stream.** An `Abort` is possible until you return the answer. If the block fails before about 16 KiB or a `flush`, the client still gets a 500. Later the reply breaks off, and the client can tell that the end is missing.
- **An `Answer` belongs to one task**, because its block may change what it captured. Make a new one for each request. The compiler refuses to capture one in a handler. To keep a reply, keep `answer.whole()`, which is nil for pieces.

### A download

`wisp.asDownload(reply, named:)` works for every reply. The name may come from a user and be in any script:

```text
Zaunkönig "1".csv
attachment; filename="Zaunk_nig _1_.csv"; filename*=UTF-8''Zaunk%C3%B6nig%20_1_.csv
```

Folio's export would end in `return wisp.asDownload(wisp.bytes(file.data, type: file.contentType), named: file.name)`.

### Do not make what the client has

`ETag` saves sending and not work. If the thing has a version, say so first:

```finch,ignore
.get("/report/{id}") { req in delivery.versioned(req, f"{report.revision}") { wisp.html(expensive(report)) } }
.put("/report/{id}") { req in delivery.versioned(req, f"{report.revision}") { save(req, report) } }
```

The first answers 304 and the second 412 (for an old `If-Match`) without running the block. **The save has to compare the version again**, as in `UPDATE … WHERE revision = ?`, since somebody can come in between.

### Events

```finch,ignore
.get("/sightings") { req in
    var last = Int.parse(req.header("Last-Event-ID") ?? "").unwrapOr(0)
    return .ok(http.Answer.events { events in
        while true {
            for sighting in sightings.after(last) {
                events.send(sighting.text, event: "sighting", id: f"{sighting.id}")?
                last = sighting.id
            }
            tasks.sleep(milliseconds: 1000)
        }
        return .ok(())
    })
}
```

- **Resuming is yours.** The browser sends the last id again. Only your data can say what came after it, so take ids from a table and not from a counter in memory. **But an id does not tell what is new if several write at the same time:** 7 can be committed before 6, and whoever asks for what came after 7 never gets 6. In a test about 1% of the rows were lost so. Read the newest fifty instead, and let the page leave out what it knows. See [RFC 0022](0022-live-pages.md).
- **The server does the rest:** a comment after 15 seconds of silence, and the end when the client leaves or the server stops. The browser connects again by itself. Answer 204 to make it stop.
- **The guard is asked only when the stream opens.** Whoever is signed out keeps it. End the stream after some minutes with `tasks.withTimeout` in the block. The browser returns and is asked again.
- **A browser opens six connections to a site over HTTP/1.1, for all tabs together.** Finch's server speaks only HTTP/1.1. So seven tabs with a stream each block the site. Put a proxy with HTTP/2 before it, or share one stream in a `SharedWorker`.
- **Take a WebSocket** if the page also sends, sends often, or needs bytes. Nothing connects it again or resumes, so that is your work.

### Bodies

```finch,ignore
.group("/api") { api in
    api.use(auth.RequireUser.new()).accepting(bytes: 16_384).post("/notes", keep)
}
```

`accepting` holds for the routes after it. The default is 16 MiB, as today. The guard answers before a byte of the body is read. A layer that must look at the body says so:

```finch,ignore
.use("signed") { req, next in
    let req = next.withBody(req)?
    if !isSigned(req.raw.body) { return .err(wisp.Abort.forbidden()) }
    return next.call(req)
}
```

Without that line `req.text()` is a 500 that names the mistake. But `req.raw.body` is then simply empty, and only `req.raw.bodyUnread` tells.

## Reference-level explanation

### The kernel

- `Kernel.begin` answers at once if there is no body. Otherwise it returns `.receive`, with the limit of the route, and runs the same layers inside.
- The reader is held by `Next` and not by `Request`. So a `Request` stays a value that can be sent to other tasks. The body is read once, and a second `withBody` gets the same bytes or the same failure.
- Before the handler of an ordinary route runs, the kernel reads the body. **So 413, 408 and 400 are now an `Abort` inside the layers.** They get the error page, the id, the headers and a line in the log without any special case.
- The limit comes from the route that the headers name, before `MethodOverride` changes the method. A form that stands in for a `PUT` has the limit of `POST` at that path, or the default.
- `BodyLimit` goes away. `accepting` replaces it, and it also counts bodies in chunks.
- There is no new limit in time. Finch gives a client 60 seconds for each 16 KiB. `receive` also wants a total. The kernel gives it 100 years, which means none, and only uploads in RFC 0002 set a real one.
- `Kernel.handle`, which tests call, collects pieces into memory. A test of an endless stream has to end it.

**What is left for `refused`** are requests without readable headers (400, 408, 431), an odd `Expect` (417), and a block that failed before its first byte (500). No request has gone through the layers there, or its reply is lost. So `Middleware` gets a second method with a default, and the kernel asks the layers from the inside out:

```finch,ignore
func refused(_ abort: Abort, request: http.Request?) -> Abort { abort }
```

`RequestId`, `AccessLog` and `SecurityHeaders` implement it. Running the ordinary layers instead would be wrong: `StaticFiles` or a sign-in would answer a request that was never complete.

### What each layer does with pieces

| Layer | With a reply in pieces |
| --- | --- |
| The 24 that only read or set headers | The same. Nothing in them changes for this |
| `ETag` | Makes no tag. If the handler set one, it still answers 304, and the block never runs |
| `Compress` | Leaves it alone, until Finch can flush gzip (see *Later*) |
| `Idempotency` | The first request gets its reply. A repeat gets the 409 that says the reply was too large to keep, as today above 1 MiB |
| `Timeout` | Ends when the handler returns. A limit for the block belongs into the block. Otherwise it would end every event stream |
| `ConcurrencyLimit` | Holds the place until the last piece, also for events. Leave long streams out of its group, or give them a limit of their own |
| `Metrics` | Counts and times until the reply begins. A second gauge counts the replies in pieces that are open |
| `AccessLog` | One line when the reply begins, for every request. If the block fails, a second line `reply broke off` with the reason, or `client left`, with the same id |
| `Kernel.sound` | The same check of the headers, before the first byte |
| `HEAD` | The headers of GET. The server does not run the block |

**Why the log has no line at the end of each stream.** When a client leaves an event stream, Finch cancels the block. Then only exit actions run, and they may not wait. The compiler refuses even `print` there. A counter works, so the gauge is right.

### When a client leaves

A block that writes gets an error at its next write, and `?` ends it. A block of `events` is cancelled at its next wait, also in silence. Put cleanup into `scoped` or a `Drop`. When the server stops, event streams end at once. Other replies get the grace period of 5 seconds.

### Files from the disk

- The tag is the size and the time of change to the nanosecond, and not a hash. nginx does the same with whole seconds *(from memory)*. So 304 needs no read. A file must be replaced and not overwritten in place, or a client could join two versions.
- Text up to 1 MiB is still read whole, so that `Compress` can shrink it. Everything else goes out as `http.Answer.file`, with ranges. `withMaxBytes` and its 500 for large files go away.

**This needed one thing from the standard library: `fs.Root.openFile(name)`.** It gives an open file that many tasks can read, with its size and time of change, and follows no links. The prototype joined paths instead, which follows links to other folders. `Folder` of `wisp_files` did that too and now uses `openFile`.

**What the tag cannot see:** a change that keeps both the size and the time. Some tools give every file the same time, so that a build can be repeated. `Assets` has a digest of the contents and is right for those.

A root in memory (`fs.MemFs`) has no open files. Its files are read whole and tagged by a hash.

### What is left of RFC 0002

All of it is built now, see *What was built* there.

Its library half exists under other names: `HttpHandler.begin` with `Intake` in place of `bodyUse`, and `http.MultipartReader`. Steps 1 and 2 of its plan are therefore done, and its first question is answered.

| Part of 0002 | Now |
| --- | --- |
| A limit for each route, the guard before the body, an error instead of an empty body | **Here**, steps 1 and 2 |
| "Large files out are not solved here" | **Here**. `Folder` can use `Answer.file` and needs no limit of 64 MiB |
| `Routes.upload`, the temporary folder, `form.file` | Left. `upload` is a third kind of endpoint beside a page and a socket. It takes the reader that `Next` holds, after the route's layers, and gives `begin` its bytes and its total time |
| `_csrf` before the first file, `form.upload`, `wisp_files` | Left, as described there |
| `Idempotency` refuses such routes at the start | Simpler: `next.withBody` on an upload route is a 500 that says why |

One claim there is too strong. The server need not keep a refused upload, but [Firefox shows the early answer only if the server goes on reading](../../../../finch-lang/docs/rfcs/0030-http-bodies.md). So memory and work are saved, and the transfer only for clients like `curl`.

**Order:** steps 1 and 2 here, then `Routes.upload`, then `wisp_files`. Steps 3 to 5 here can come before or after.

### What goes where

`fs.Root.openFile` belongs in Finch: only the library can do it, and any program that serves a folder needs it. `asDownload` stays in `wisp`. The quoting has one right form, but which characters of a name to replace is taste. The source of events, their ids and who may still listen stay in the application.

## Drawbacks

- **All layers get a type that is not `Send` and not `Equatable`.** Tests that kept a reply or compared two had to change. That was four places in the tests of `wisp`.
- `http.Response.bytes(…)` in a handler no longer compiles. Folio does so in five places, and roost and the starter nowhere. `wisp.bytes(data, type:)` replaces it.
- A 500 before the first byte has another request id than the line in the log with the reason, because Finch asks `refused` without the lost reply.

## Rationale and alternatives

- **Do nothing.** Put files and events behind another server. The foreign 413 and the late 401 remain.
- **A second kind of reply**, `enum Reply { case whole(…); case pieces(…) }`. `http.Answer` is that enum already, one level deeper, and layers that set headers need not look.
- **A separate kind of route** (`routes.answer`, `routes.events`), whose layers are shown only status and headers, as for sockets ([middleware.finch:58](../src/middleware.finch#L58)). The comparison thought this likely. Nothing in `wisp` would change its type. But `ETag` and `Idempotency` would see an empty body and could not tell it from a real one, and a route could not answer a file or a page as needed. With `Answer`, the compiler found every layer that looks at a body.
- **A limit for each route, through `.collect`.** It is simpler, but strangers are still asked last, and the 413 stays outside.
- **A body that `Request` reads when asked.** Then no `Request` could go to another task.
- **A hash as the tag of a file, remembered by time of change.** Several servers would agree on it. But it trusts the same time of change, and needs memory.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Rails** | [`Live`](https://api.rubyonrails.org/classes/ActionController/Live.html) runs the action in a second thread. Without `close` the socket "may be left open forever". [`send_file`](https://api.rubyonrails.org/classes/ActionController/DataStreaming.html) warns to clean the path | The block owns the end. [`Rack::ETag` collected whole streams](https://github.com/rack/rack/issues/1619), and the advice was to remove it. Here a layer cannot do that unnoticed |
| **Django** | [`StreamingHttpResponse`](https://docs.djangoproject.com/en/6.0/ref/request-response/#streaminghttpresponse-objects) is another class without `content`. Under WSGI it takes a whole worker. The wrong kind of iterator is read to its end first, with a warning | A second type is right. Sync and async should not be the user's problem, and in Finch they are not. ["Many middleware can't function normally"](https://docs.djangoproject.com/en/6.0/ref/request-response/#streaminghttpresponse-objects), so say for each what it does. [Gzip held streams back until March 2026](https://code.djangoproject.com/ticket/36293) |
| **Laravel** | [`stream`, `streamJson`, `eventStream`, `download`](https://laravel.com/docs/12.x/responses). Without a generator you call `ob_flush` and `flush` yourself. File names must be ASCII | Pleasant names. The flushing and the ASCII rule are what not to copy |
| **Spring** | [`SseEmitter` is kept somewhere and written by other threads](https://docs.spring.io/spring-framework/reference/web/webmvc/mvc-ann-async.html). It gives no notice when a client leaves, so you should send something regularly. `StreamingResponseBody` writes to the output. WebFlux [streams a `Flux`](https://docs.spring.io/spring-framework/reference/web/webflux/controller/ann-methods/return-types.html) | Sending and closing from two threads [caused a deadlock](https://github.com/spring-projects/spring-framework/issues/33421). Here one block sends, on one task |
| **Ktor** | [`respondBytesWriter`](https://ktor.io/docs/server-responses.html) closes by itself. [SSE](https://ktor.io/docs/server-server-sent-events.html) has a heartbeat that you must ask for. Compression skips it | The same block. The heartbeat should be there without asking |
| **Phoenix** | [`chunk` returns an error](https://plug.hexdocs.pm/Plug.Conn.html) that the loop has to look at. `send_file` uses the system call | An overlooked error goes on computing for nobody. In Finch `?` is the usual way, and every later write fails too |
| **axum** | The body is one type, whole or not. [Keep-alive for events is off by default](https://docs.rs/axum/latest/axum/response/sse/struct.Sse.html). [tower-http](https://docs.rs/tower-http/latest/tower_http/timeout/index.html) has separate time limits for a request and for a body | Closest to this design. A time limit for the answer and one for the body are two things |

The six connections, the comment every 15 seconds and the meaning of 204 are in [the HTML standard](https://html.spec.whatwg.org/multipage/server-sent-events.html) and at [MDN](https://developer.mozilla.org/en-US/docs/Web/API/Server-sent_events/Using_server-sent_events). The two forms of a file name and their order follow [RFC 6266](https://www.rfc-editor.org/rfc/rfc6266#appendix-D).

`versioned` differs from the standard in one point. It takes `W/"7"` in `If-Match`, because `Compress` made the tag weak on its way out. Otherwise every save from a compressed page would be a 412.

## Verification

- Every row of the table of layers has a test over a real connection. The rows for `ETag`, `Compress`, `Timeout` and `ConcurrencyLimit` have one in the prototype.
- 401 before the first byte of the body, with a length and with chunks. 413 with the error page, the id and one line in the log.
- Memory grows by less than 1 MB for each client that takes 50 MB. After a stop the count of open replies is zero.
- **What would stop it:** a small JSON reply that takes more than 2% more work.

## Plan

1. **`Reply` with `http.Answer`, `wisp.bytes` and `asDownload`**, and the table of layers. `Kernel.begin` with `.collect`, so streams and events work. Useful alone.
2. **The body after the layers:** `next.withBody` and `accepting`. `BodyLimit` goes away.
3. `Middleware.refused`.
4. `delivery.versioned`.
5. *Standard library:* `fs.Root.openFile`. Then `StaticFiles` from the disk.

## Unresolved questions

1. **Should every reply be an `http.Answer`, and not only those of special routes?** Recommended: yes. The compiler then finds each layer that has to decide, and there is one kind of handler.
2. **Should the layers of a route run before its body is read, on all routes?** Recommended: yes. Otherwise early refusal is something to remember.
3. **Should Finch get `fs.Root.openFile`?** Recommended: yes. Without it step 5 is not safe.
4. **May the tag of a file be its size and time of change?** Recommended: yes. Tools that keep the old time on a changed file of the same size would break it, and nginx lives with that.
5. **Should `Middleware` get a second method, `refused`?** Recommended: yes. Without it a visitor with too many cookies gets a bare 431 that no log mentions.

**Later:** compressed streams. `compress.gzipWriter` cannot flush, so it would hold back what a block flushed, the mistake of Django. With a `flush` there, `Compress` could take streams of text without a known length.

## What was checked

- **Run, in a copy with all of the above except the gauge of `Metrics`, the limit in time and `openFile`:** 396 tests of `wisp`, 15 of them new, and all 205 of folio. Roost, `wisp_sessions`, `wisp_cli` and the starter compiled unchanged, and folio after five changes. Five of 29 layers had to change for the type. `Csrf`, `MethodOverride` and `Idempotency` call `withBody`.
- **Run against the server:** the 401 for 1 GB of which no byte was sent, 413 with a length and with chunks, 431, a block that fails before and after its first byte, `HEAD`, a range, 304, events that resume, a client that leaves, and the stop with an open stream.
- **Measured** on an M1 mini with other processes at a load of about 2, over `localhost`, release builds. Small JSON in six rounds of 3,000 requests: 25,560 a second before and 25,270 after, with 108 µs of processor time both times. A `POST` of 1 KB: 26,120 and 24,640, with 104 and 108 µs. The rounds differ by more than that, so this shows no large cost and does not prove the 2%. 59 MB of CSV from a stream: 16 MB of memory.
- **Read:** Finch's `http`, `fs`, `io` and `compress`, its RFC on HTTP bodies, and the linked pages, some only as summaries. What browsers do with an early answer was measured there and not again.
- **Not tried:** a browser, TLS, a proxy, Linux, `Routes.upload`, `Metrics` with streams, and a replay of `Idempotency` for a stream.

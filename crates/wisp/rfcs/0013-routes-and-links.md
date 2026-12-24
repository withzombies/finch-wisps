# RFC 0013: Routes for the rest of a path, links that cannot break, and applications inside others

**Status:** Accepted on 24 December 2026 and **implemented**. The starter has no page with a parameter, so there `Path` would only add lines, and it uses plain texts. No real application mounts another yet: only the forum of `scenarios/mount_tests.finch` does, so expect faults there. `Kernel.url(for:)` is gone, and names of routes stay for [RFC 0007](0007-languages.md).

## Summary

Five things that belong together:

1. **`{path...}`** as the last segment takes the rest of a path. It answers only where no other route fits, and never below the prefix of a group that it is not in.
2. **`req.segment("code")?`** replaces `req.param("code") ?? ""`. A misspelt name is a 500 that says so, and no longer a 404.
3. **`wisp.Path<T>`** is the address of a route as a value. The same value registers the route and makes the links, so neither can be misspelt alone.
4. **`delivery.Assets`** reads a folder when the program starts. Its files get addresses that browsers may keep for ever. There is no build step.
5. **`routes.mount(forum.routes())`** takes in an application that was written alone, with its own routes, middleware, files and error pages.

```finch,ignore
static func bird() -> wisp.Path<Uuid> { wisp.Path.new("/birds/{id}") }

routes.get(at: Paths.bird()) { req, id in show(db, id) }        // id is a Uuid
html.a("Wren").attr("href", Paths.bird().link(wren.id))
```

## Motivation

**A typo becomes a 404.** All six uses of `param` in the two apps replace nil by an empty text, such as [rooms_api.finch:47](../../../apps/roost/src/web/rooms_api.finch). This program compiles and starts:

```finch
.get("/m/{code}") { req in
    let code = req.param("cod") ?? ""
    if code != "kite" { return .err(wisp.Abort.notFound("room")) }
    return wisp.text("welcome")
}
```

`GET /m/kite` answers `404 room not found`. Nothing in the reply or the log points to the name. No such mistake is in the apps now.

**There is no route for the rest of a path.** `/r/{path...}` is refused as malformed. So:

- Folio registers one page eight times ([lib.finch:73](../../../apps/folio/src/lib.finch) to 80), and roost twice. A page that is added only to the client gives a 404 when it is loaded again.
- `StaticFiles` cannot be a route for a folder, and [says so](../src/delivery/static_files.finch). It stands outside of the router, where no group's middleware covers it.

**Nobody uses `Kernel.url(for:)`.** The kernel is made from the routes, so a handler inside them does not have it. Addresses are written as text: `f"/d/{id}"` in folio ([api.finch:45](../../../apps/folio/src/web/api.finch)), `"/sightings"` in the starter ([pages.finch:18](../../wisp_cli/starter/src/pages.finch)). A link to the next page of a search cannot keep the search, because the decoded query is private.

**Files have no address that may be kept.** Roost serves three scripts that must fit together, without any `Cache-Control`. Folio works out a digest of its files by hand for its worker ([lib.finch:69](../../../apps/folio/src/lib.finch)). `CacheControl.immutable()` is there "for files whose name changes when their content does", and nothing makes such names.

## Guide-level explanation

### The rest of a path

A program whose pages are drawn in the browser has one page for many addresses:

```finch,ignore
wisp.Routes.new()
    .get("/") { _ in wisp.html(page) }
    .get("/{page...}") { _ in wisp.html(page) }
    .group("/api") { api in api.get("/birds/{id}", show) }
```

| Request | Answer |
| --- | --- |
| `/account`, `/d/7/history` | The page |
| `/api/typo`, `/api` | 404. The group `/api` owns what is below its prefix |
| `POST /account` | 405, `Allow: GET, HEAD` |
| `/account/`, `/a%2Fb`, `/a/..` | 404 |

So a mistyped address of the API never gets a page with status 200. With this folio needs three lines for its page instead of eight: the two above, and `/d/{id}`, since a group has that prefix.

If wrong addresses must be a 404 for search engines, list the pages, as today.

### What stands in the path

```finch,ignore
let code: String = req.segment("code")?
let id: Uuid = req.segment("id")?
```

The type decides, also for numbers. What cannot be read as this type is a 404, since `/birds/abc` names no bird. A name that the route lacks is a 500, and the log has the reason: `the route /m/{code} has no segment "cod"`. A rest is read the same way, as one text: `guide/intro.md`.

### Paths as values

Put the addresses that something links to in one place:

```finch,ignore
static func birds() -> wisp.Path<wisp.Nothing> { wisp.Path.plain("/birds") }
static func bird() -> wisp.Path<Uuid> { wisp.Path.new("/birds/{id}") }
static func picture() -> wisp.Path<PictureAt> { wisp.Path.new("/birds/{id}/pictures/{hash}") }
```

One parameter needs no name in the handler. Several are a struct, here `PictureAt` with `id` and `hash`, whose fields are the names in the braces. `Kernel.new` compares them, so the program does not start with a mistake:

```text
/i/{id}/{invitation}   has no parameter invitatoin
/i/{id}                has no parameter invitation
/b/{n}                 is outside of the group /api
```

A `Path` is always whole. In `group("/api")` it has to begin with `/api`, so the link is what you read. Use a plain text for routes that nothing links to.

### Other links

```finch,ignore
req.linkWith(["page": "3"], without: ["cursor"])      // /birds?q=red%20kite&page=3
routes.moved(from: wisp.Path<Uuid>.new("/vogel/{id}"), to: Paths.bird())
site.origin() + Paths.bird().link(id)
```

- `linkWith` keeps the rest of the query in its order, for pages and filters.
- `moved` answers GET with a 301 and keeps the query. Both paths have the same `T`, so nothing can be missing. Browsers may remember a 301 for good, so use it only when the old address is dead.
- **Letters need a whole address.** It starts with the configured one, `site.origin()` in [RFC 0008](0008-settings.md). There is no function that takes it from the request, because whoever sends the request chooses the `Host`.

### Files that browsers may keep

```finch,ignore
let assets = delivery.Assets.open("public", at: wisp.Base.at("/assets"))?
let css = assets.link("app.css")?                     // /assets/VV2SLu7ArbOz6pKOF3dyAw/app.css
let routes = assets.attached(to: pages(css))
```

Ask for the links when the program starts. Then a wrong name stops it: `there is no public file ap.css`.

**The digest is one for the whole folder.** So `url(img/bird.svg)` in a style sheet and `import "./lib/name.js"` in a script lead to the same folder by themselves. Nothing is rewritten. In Chrome the first page asked for five files, and the second page for none.

`/assets/app.css` still works. Browsers ask each time whether it changed.

### An application inside another

A forum, an admin area or a package from somebody else. It is told where it stands, and makes all its addresses from that:

```finch,ignore
// in ForumPaths, which holds the base
pub func topic() -> wisp.Path<Int> { self.at.path("/topics/{id}") }

pub func routes() -> wisp.Routes {          // of Forum, which has `at`, `back` and its store
    wisp.Routes.new(at: self.at)
        .errorPage { req, abort in self.sorry(abort) }
        .get(at: self.paths().topic()) { req, id in self.show(id) }
}
```

The host chooses the place, puts its own middleware around it, and links into it with the same paths:

```finch,ignore
let forum = Forum.new(at: wisp.Base.at("/staff/forum"), back: Paths.home(), store)
let routes = wisp.Routes.new()
    .get("/") { _ in home(forum.paths().topic().link(7)) }              // /staff/forum/topics/7
    .group("/staff") { staff in staff.use(staffOnly).mount(forum.routes()) }
```

- **Links to itself** come from its `Base`, so they are right wherever it stands. **Links to the host** are arguments, like `back`. A package cannot know the pages of its host, so it has to ask, and the host cannot forget the answer.
- **Alone**, it is `forum.routes().build()`. Test it below a prefix such as `/x` as well. Then an address that was written as text shows as a 404.
- **It draws its own failures**, also for addresses that it does not have. `/staff/forum/typo` is the forum's 404, and `/staff/typo` the host's.

## Reference-level explanation

### Which route wins

A word wins over `{name}`, and `{name}` over `{path...}`. The first difference between two patterns decides, as today. If a branch leads nowhere, the search goes back, as today.

- A rest is the last segment and takes one or more. `/files/{path...}` does not answer for `/files`.
- **A group owns its prefix.** When the search has entered the prefix of a group and found nothing, no rest outside of that group answers. A rest inside does. `{name}` behaves as before, and `group("/")` owns nothing.
- Two rests at the same place with the same method collide, whatever their names. `Kernel.new` refuses them, as it does two parameters.
- The method is looked at last. `POST /login` and a rest with GET give 405 for `GET /login`, so register the page there too.

In `Signpost` this is one more field for the rest, one mark for the end of a prefix, and a search that can answer "closed". No pattern has a regular expression, so collisions stay easy to find.

### What a value may be

Segments are split first and decoded afterwards, once.

- `{name}` refuses an empty segment, as today, and one with the character 0, which PostgreSQL does not take in a text *(from memory)*.
- `{path...}` also refuses any segment that is `.` or `..`, or has `/`, `\` or a control character.

So a rest joined with `/` cannot leave a folder, and has one meaning. `{name}` still takes `a%2Fb` and even `..`. It is an opaque text, so never use it as a file name unchecked.

### Links

`link` always answers with a text, because a page is no place for `?` on each line. That needs an answer for texts that no address can hold. Clients take `..` and also [`%2E%2E`](https://url.spec.whatwg.org/) for the parent, so a form for a user named `..` would go to `/delete` instead of `/users/../delete`. An empty segment can make `//`, which begins another host. **Such a value becomes `%00`, which no parameter accepts.** The link gives a 404 and never leads anywhere else. Numbers and UUIDs are never affected.

`T` is read and written by the codecs that the compiler makes, so numbers, texts, both kinds of UUID and enums with their own codec work, and `wisp` need not know `wisp_orm`. Numbers have one form: `/birds/07` is a 404. For the check at the start, `T` is decoded from stand-ins, as `wisp_orm` does to learn the columns of a row. A type that refuses the stand-ins cannot be asked for all its fields. Then a wrong name is the 500 of the first request.

**What finds which mistake:**

| Mistake | Found by |
| --- | --- |
| Name or type of a single parameter, or a link without a value | The compiler |
| Field and pattern differ | `Kernel.new` |
| `req.segment("cod")` | The first request, so the first test |
| A `Path` that no route was registered with | Nothing. Its links are 404 |

`Kernel.new` cannot look into a closure, and calling handlers to try them could write or send. The compiler could check texts only with macros, which Finch does not have.

### With languages

[RFC 0007](0007-languages.md) registers routes once for each language, by name, and proposes `req.url(for:)`. Paths fit in without a change to `each`: the words of a language hold them, as in `words.bird()` with `/de/voegel/{id}`. The handler has the words already, a letter has them too, and the check for groups refuses a wrong prefix. The names stay for what `each` compares, for the redirect at `/` and for the language switch. Each language owns its prefix, so `/de/tippfehler` is a 404 and not the page of a rest.

`Kernel.url(for:)` and step 2 of RFC 0007 are not needed, so there is one way to make links.

### Assets

- **Read once, kept in memory.** If the bytes came from the disk later, a changed file could go out under the old digest. The digest covers names and contents, with 128 bits of SHA-256. Hidden files and links are left out, as in `StaticFiles`.
- With a digest: `public, max-age=31536000, immutable`. By the plain name: `no-cache` and an `ETag`.
- `attached` mounts `/assets/{file...}`, so the middleware of the routes around it holds, and `/assets/typo.js` is a 404 even beside a rest.
- `assets.digest` is public, for a worker like folio's.
- Large files and folders that change stay with `StaticFiles`. How replies are sent is the subject of [RFC 0011](0011-answers-in-pieces.md). `Assets` only needs a reply with bytes and headers.

**During a release two versions run.** A page of one may ask the server of the other:

- **An unknown digest is a 404 with `no-store`**, and never the present file. Otherwise a new script would run in an old page, and a shared cache could keep the wrong file under that address for a year.
- A proxy can then ask the next server. nginx does it with [`proxy_next_upstream http_404`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html), and never counts a 404 against the server.
- `assets.withEarlier(folder)` also serves the files of the last version, under their digest. (In the prototype it takes an open `fs.Root`.) That helps pages that were opened before and load a script later.

**Import maps** are needed only for names without a path, as in `import "elm"`. The application writes the map with `assets.link`. It stands inline, so under a strict policy it needs the nonce.

### Mounting

```finch,ignore
Base.root()   Base.at("/forum")   base.below("/files")          // -> Base
base.path<T>("/topics/{id}")                                      // -> Path<T>, whole
Routes.new(at: base)   routes.mount(other)   routes.base()        // where this group stands
routes.errorPage(_ draw: ((Request, Abort) -> String) & Send)     // -> Routes
```

**The unit is `Routes`, and a `Kernel` cannot be mounted.** `mount` copies the routes into the one table, with whole patterns. So nothing is cut off a path and nothing has to be put back. A kernel has layers for everything, so mounting one would give two request ids, two log lines and two sets of security headers. Who wants the same application on a [private address](0014-work-beside-the-server.md) makes a kernel of its routes and gives it to `also`.

| | What holds |
| --- | --- |
| Middleware | The kernel's, the host's group, then its own. As in any group, layers of `Routes` do not run for an address without a route |
| 404, 405, HEAD, sockets, `/%66orum` | As for all routes. It owns its prefix, so no `{path...}` of the host answers for it |
| Error pages | The longest prefix with an `errorPage` draws every failure below it, whoever refused, also the host's guard. It gives only the HTML. The kernel sets the status and the headers, and hides the reason of a 5xx. Programs still get JSON. On the outermost routes it is the function for error pages of RFC 0007 |
| Metrics, the command `routes` | They see `/forum/topics/{id}`, and all names of layers in order |
| `walk` of [RFC 0017](0017-doors.md) | It reads the same list. A route that comes with an update of a package has no row, so the test fails, as it should |
| State, files | In the value that made the routes. `Assets.open(folder, at: base.below("/files"))` |
| Who is signed in | `req.principal`, from the host. Sessions of its own need a cookie with another name. A narrower cookie `Path` [protects nothing](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Cookies) |
| `Routes.each` of RFC 0007 | `site.mount(forum(at: site.base().below("/forum"), words))`, once for each language |

**What finds which mistake.** A text instead of a `Base`, no way back, or a page of the host that needs a parameter: the compiler. The rest: `Kernel.new`.

```text
/topics/{id}                   is outside of the group /f            Path.new instead of base.path
/forum                         is outside of the group /admin        mounted in the wrong group
/forum/topics/{n}              conflicts with /forum/topics/{id}     the host has it too
/{tenant}/forum/topics/{id}    has 2 parameters for one value        a parameter in the base
```

Two error pages for one prefix are refused as well. A place with a parameter does not work, because links would need its value. An application for many tenants knows of them, and has them in its own paths. An address written as text is found by no check.

**Work beside the server is not mounted.** `Routes` starts nothing. An application with work of its own also offers `func working(in program: Program) -> Program`, and its README has to say so. Those with jobs in `wisp_queue` hand theirs to the host's queue.

**The standard library** needs nothing. Only web programs want this, order and ownership are choices, and nothing needs private parts. The router of `http` can stay as it is.

**The application keeps:** where the paths are listed, which pages the client has, loading a row and asking for permission, the public address, and deleting the folder of an old version.

## Drawbacks

- A rest also answers for `/favicon.ico` and `/robots.txt`, with status 200 and a page. Register those.
- One changed file makes browsers fetch all of them again. The client of folio is 1 MB, and roost's 0.3 MB.
- A change to a style sheet shows only after a restart. Today it shows at once in the starter.
- `get(at:)` stands beside `get`, since Finch refuses two functions that differ only in their types. Helpers for many routes, such as folio's `doors`, still read `req.segment("id")` by name.
- A mounted application is trusted code, and can read the cookies of its host. Its package has no place for files, so it brings them as text in the source or asks for a folder.

## Rationale and alternatives

- **Do nothing.** The apps work. But each new one writes `?? ""`, lists its pages and has no answer for caches.
- **A rest that answers for everything.** Simple, and `/api/typo` is a page with status 200. The program that calls the API then fails while reading JSON.
- **`Path1<A>`, `Path2<A, B>`**, as `web.md` suggests. Two ids of one type can be swapped, and there is a type for each number.
- **`link` answers with a `Result`.** Honest, but then `f"/birds/{id}"` is easier to write, and people will write it.
- **A digest for each file.** Browsers keep more. But then `url()` and `import` have to be rewritten by patterns, or lead to plain names that are asked for each time. So does `?v=…` after the name.
- **Mount a whole `Kernel` and cut the prefix off**, as most others do. Each link then has to find the prefix again, in the request or in a global, and the list of routes ends at the door.
- **Give the base only inside `mount("/forum") { base in … }`.** Nobody could then link into the forum from routes that come before it, or from a letter.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Rails** | [`*other`](https://guides.rubyonrails.org/routing.html), the first route in the file wins. `_path` and `_url`, the second with the host of the request. Redirects are 301, with a warning that they are remembered | Order in the file is a trap. Whole addresses from the request are too |
| **Propshaft** | [Rewrites `url()`](https://github.com/rails/propshaft). In JavaScript one has to write `RAILS_ASSET_URL`. [Import maps](https://guides.rubyonrails.org/working_with_javascript_in_rails.html) give modules their versioned files without a build | No bundler is needed. One digest for each file costs rewriting |
| **Django** | [Converters](https://docs.djangoproject.com/en/6.0/topics/http/urls/) `int`, `uuid`, `path`. `reverse` fails when it runs | Read before the view, 404 if it does not fit. We do the same |
| **Django**, files | [`ManifestStaticFilesStorage`](https://docs.djangoproject.com/en/6.0/ref/contrib/staticfiles/) rewrites by pattern, also in comments, which "may crash". Imports are experimental. Its users met [missing source maps](https://code.djangoproject.com/ticket/33353) that stop the release. [WhiteNoise](https://whitenoise.readthedocs.io/en/stable/django.html) adds the header for ever | **The strongest reason not to rewrite.** An unknown name is an error, which we keep |
| **Laravel** | [Wayfinder](https://github.com/laravel/wayfinder) (beta) and [Ziggy](https://github.com/tighten/ziggy) write the routes out for the browser. Links in letters [use the `Host`](https://laravel.com/docs/13.x/passwords), and the guide for passwords warns of it | Generated files get old. `mergeQuery` is our `linkWith` |
| **Phoenix** | [`~p"/posts/#{post}"`](https://phoenix.hexdocs.pm/Phoenix.VerifiedRoutes.html), the compiler warns if no route fits. [`phx.digest.clean`](https://phoenix.hexdocs.pm/Mix.Tasks.Phx.Digest.Clean.html) keeps two earlier versions | Better than ours, and needs macros. Old files must stay a while |
| **Ktor** | [A class for each route](https://ktor.io/docs/server-resources.html), read by the serializer, with `href`. [`{param...}`](https://ktor.io/docs/server-routing.html) may be empty | The model for `Path<T>`. A class inside a class for each part is more than we need |
| **Spring** | [A version for the whole path](https://docs.spring.io/spring-framework/docs/current/javadoc-api/org/springframework/web/servlet/resource/VersionResourceResolver.html), "useful when using JavaScript module loaders". A wrong version [finds nothing](https://github.com/spring-projects/spring-framework/blob/main/spring-webmvc/src/main/java/org/springframework/web/servlet/resource/VersionResourceResolver.java) | The same design as ours, but there somebody chooses the version |
| **Vite** | [Tells users to keep the files of the last release](https://vite.dev/guide/troubleshooting.html), since old pages load parts later | `withEarlier` |

**Applications inside others:**

| System | What it does | What it teaches |
| --- | --- | --- |
| **Rails engines** | [`isolate_namespace`, and `main_app.root_path`](https://guides.rubyonrails.org/engines.html) for the host. Without the proxy a link "may end up going to undesired locations" | Two kinds of links with one name. Here they are different values |
| **Django** | `include` with [`app_name`](https://docs.djangoproject.com/en/6.0/topics/http/urls/) and an instance namespace, looked up in five steps. [`handler404`](https://docs.djangoproject.com/en/6.0/topics/http/views/) belongs to the root *(for included ones from memory)* | Names need rules for which one is meant |
| **Flask** | A [blueprint](https://flask.palletsprojects.com/en/stable/blueprints/) cannot answer a wrong address, since it "does not "own" a certain URL space" | **Owning the prefix is what makes a 404 of one's own possible** |
| **Phoenix** | [`forward`](https://phoenix.hexdocs.pm/Phoenix.Router.html) cuts the prefix off. A router can be forwarded to only once, or its links are wrong | The place must be a value, not a property of the module |
| **Express** | [`app.mountpath`](https://expressjs.com/en/5x/api/application) can be a list, and `app.path()` "can become very complicated". Some settings are inherited, others not | Know the place before, not after. No settings to inherit |
| **Axum** | [`nest`](https://docs.rs/axum/latest/axum/struct.Router.html) cuts the prefix off and inherits the fallback | A 404 of its own, else the host's: as here |
| **FastAPI, Starlette** | [`mount`](https://fastapi.tiangolo.com/advanced/sub-applications/) with `root_path`, whose handling [broke mounted files](https://github.com/encode/starlette/discussions/2557) in 0.35. Startup code of a mounted application [never runs](https://github.com/encode/starlette/issues/649), open since 2019 | Say plainly that work is not mounted |

Google calls a page with status 200 for a wrong address a [soft 404](https://developers.google.com/search/docs/crawling-indexing/javascript/fix-search-javascript), and advises a real 404 or `noindex`.

## Verification

The tests of the prototype come along: the matcher against the standard router and against a plain list, links from random texts that lead back to that text or to a 404, and two versions side by side. If the starter gets longer with `Path`, the design is wrong.

## Plan

1. **`req.segment`**, and `param` and `intParam` go. **S.**
2. **`{path...}`** and groups that own their prefix. **S.** The comment in `StaticFiles` goes.
3. **`Path`**, `get(at:)` and the others, `moved`, `linkWith`. **M.** The starter uses them.
4. **`Assets`** with `withEarlier`. **M.** Needs step 2. The starter uses it instead of `StaticFiles`.
5. **`Base`, `mount`** and `errorPage`. **M.** Needs steps 2 and 3. A second real application has to use it, or its faults stay hidden.

`Kernel.new` needs an error of its own with a reason, as RFC 0007 says too. `HttpError.invalidRoute` prints ours as "conflicts with has no parameter".

## Unresolved questions

Answered with yes on 24 December 2026: `Path` is the one way to make links (1), a group owns its prefix (2), one digest for the whole folder (3), an unknown digest is a 404 (4), `req.param` goes (5). Open, about mounting:

6. **Does the error page follow the address, also when the host's guard refuses?** Recommended: yes. One rule, and a visitor stays in one design.
7. **Is it enough to document work that a mounted application needs?** Recommended: yes, until a package has some. Later `Routes` could name it, and `Program` refuse to start without it.

## Future possibilities

A list of a program's `Path` values, so that a test finds those without a route. Compressed copies, made once at the start. `StaticFiles` as a route with a rest, if RFC 0011 wants it. `static let` on types would make `Paths.bird` a constant without `()`.

## What was checked

- **Run on today's `wisp`:** the typo, the refused `/r/{path...}`, and that `/{page}` answers for `/api`.
- **Run as a prototype**, in a copy: the design above except `site.origin()`, and `post`, `put` and `patch` with `at:`. All tests of the copy pass, with the comparison to the standard router unchanged.
- **Random tests:** 20,000 tables with rests and groups, of which 6,433 were valid, with 10 requests each. The list and the matcher always agreed. 40,000 links from odd texts: 20,357 came back whole and 19,643 were 404.
- **In Chrome**, against the prototype on this machine: `@import`, `url()`, a module that imports another, and one loaded later. The second page fetched no file. Other browsers were not tried.
- **Two versions:** the 404 for the other's digest, and `withEarlier`. The prototype does not send `no-store` with that 404 yet. No proxy was tried.
- **Mounting**, in the prototype: a forum with links, layers, files, a socket and error pages, mounted twice in one host, once behind a guard, then alone, and once for each of two languages with `group`. HEAD, 405, `/%66orum`, the pattern in `facts()`, and all refusals shown, those of the compiler too. All 389 tests pass.
- The copy is `wisp` at `90d5b11`. The code has changed since, and the prototype was not moved.
- **Not run:** `Routes.each`, `walk` and `also`, which do not exist yet, a conversation over a mounted socket, and an application with its own sessions.
- **Not measured:** the speed of the search, and the start with many files. **Read:** the linked pages, mostly through summaries. Vapor's page on routes says nothing of this, and Ktor's modules and Koa were not looked up. Django's ticket only as a search result.

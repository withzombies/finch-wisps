# RFC 0005: Testing a program as a browser would

**Status:** Accepted on 24 December 2026 and implemented on the same day. *What was built* at the end says what came out otherwise. *Today* means `90d5b11` with the Finch installed on 24 December 2026. The examples ran against a prototype outside this repository. They show the proposed form.

## Summary

A test can call `kernel.handle(request)` without a network. But nothing keeps the cookies, follows a redirect or sends the form that a page shows, so each application writes that by hand. This proposes a crate `wisp_testing` that programs name under `[dev-dependencies]`:

```finch,ignore
let sent = wisp_testing.Browser.new(kernel).get("/").submit(["bird": "Wren", "place": "Bath"])
#expect(sent.status() == 303 && sent.follow().shows("Wren in Bath"))
```

`Browser` is a value. Requests answer with a `Page`, and `page.browser` is the browser after it. `submit` sends the hidden fields too, so the protection against forged forms stays on. Nothing is faked: sessions, letters, jobs and clocks are the program's own.

## Motivation

**The same helper was written three times, and none is complete.**

| Where | What it does | What it lacks |
| --- | --- | --- |
| [`Browser`](../../../apps/folio/src/scenarios/api_tests.finch) in folio, line 11 | Sends one cookie | Never takes a new one from a reply |
| [`Visitor`](../../../apps/roost/src/app_tests.finch) in roost, line 14 | One cookie, `Host` and `Origin` | A new cookie only through `keeping`, and it knows one at a time |
| [`send`](../../wisp_cli/starter/src/app_tests.finch) in the starter, line 12 | Opens the page, sends its form | Works for one form of one page |

The starter teaches this to everybody who runs `wisp new`:

```finch,ignore
let cookie = (page.headers.get("Set-Cookie") ?? "").split(separator: ";")[0]
let token = page.text().unwrapOr("").split(separator: "name=\"_csrf\" value=\"")[1].split(separator: "\"")[0]
```

**It goes wrong without anybody noticing.** Folio cuts cookies in four more places. One of them, `account_tests.finch:167`, forgot to cut, and sends `Path` and `HttpOnly` along as if they were cookies. The test passes because `req.cookie` finds the first name. No helper looks at `Secure`, `Path` or the expiry, so no test would notice a cookie that a browser refuses.

**There is more of it.** `following` stands word for word in two files of `wisp` (`auth_help_tests.finch:15`, `security_help_tests.finch:14`), and `csrf_tests.finch:54` and `sessions_tests.finch:32` cut cookies as well. Roost finds the code of a room by splitting JSON at `"code":"`. Folio writes the headers of a WebSocket by hand (`access_tests.finch`, `opening`).

## Guide-level explanation

### Set up

```toml
[dev-dependencies]
wisp_testing = { workspace = true }
```

Put such tests in `tests/`, where they use the program through its public functions. In `src`, `@Test import wisp_testing` works inside `@Test` functions, but not in a helper beside them, since a helper is ordinary code.

### Pages and forms

```finch,ignore
@Test
func aWrongFormComesBack() {
    let page = visitor(office()).get("/").submit(["bird": "Wren", "place": " "])
    #expect(page.status() == 422 && page.shows("is required"))
    // "Wren" is still in the form, so only the place is missing.
    #expect(page.submit(["place": "Bath"]).follow().shows("Wren in Bath"))
}
```

- `get` opens a page. `fetch(.post, "/api/rooms", room)` asks as a script would, with JSON. `send(request)` sends any `http.Request`.
- `submit` fills in the form of the page. If there are several, say which: `submit([:], to: "/save", pressing: "Publish")`.
- `click("Edit")` follows the link with these words.
- `follow()` goes where a redirect points, **one step at a time**.
- `text()` is what a person reads. `shows("…")` looks in it. `body()` is what was sent.
- `let room: Room = page.json()` reads an answer with a type.

A mistake in the test ends it with the reason, such as `the form has no field 'brid', only bird, rare, big, sex, size, notes`.

### Several people, and the same one twice

A browser is a value, so there is nothing to reset between tests. An old value is a browser that has not heard the news, such as a thief with a copied cookie:

```finch,ignore
let changed = ada.fetch(.post, "/api/account/password", wish)
#expect(changed.browser.fetch(.get, "/api/me").status() == 200)
#expect(ada.fetch(.get, "/api/me").status() == 401)
```

`ada.visiting(kernel)` is the same browser after the server restarted.

### Signed in, without the password

```finch,ignore
let ada = browser.signedIn(sessions, as: "ada")
```

This begins a session as `auth.Sessions.signIn` does, and takes the cookie. Every request then passes the program's own layers, which look the person up. A program with cookies of its own gives any reply that carries them to `browser.keeping(reply)`. For API tokens there is `browser.withHeader("Authorization", "Bearer …")`.

### Time, letters and jobs

```finch,ignore
let clock = wisp_testing.MovingClock.new(at: datetime.Instant.now())
// Give `clock` to the browser and to what the program builds, with `withClock`.
#expect(browser.fetch(.post, "/invite").status() == 204 && mail.sent().isEmpty)
#expect(chores().drain(db, clerk, wisp_queue.Shift.new()) == .ok(1))
let link = mail.sent()[0].text.split(separator: "\n")[1]
#expect(browser.get(link).status() == 200)
clock.advance(seconds: 3601)
#expect(browser.get(link).status() == 403)
```

`MemoryMailer` and `drain` exist and are enough. Hand the mailer to the program like any other, and run the jobs when the test wants them. So there is no waiting in a loop as in folio's `letter(to:count:)`.

### WebSockets

```finch,ignore
#expect(nobody.refusal(ofSocket: "/echo").map { page in page.status() } == .some(401))
#expect(ada.talk("/echo") { line in line.receive() } == .ok(.text("ada")))
```

## Reference-level explanation

### The browser

| | |
| --- | --- |
| Address | `https://site.test`, unless `at:` names another. HTTPS, because `Sessions` marks its cookies `Secure` by default |
| Headers it adds | `Host`, `Cookie`, and `Origin` on everything but GET and HEAD. A header in the request itself wins |
| Client address | `192.0.2.1`, or `from("203.0.113.9")`, as the address of the connection. A proxy is `from("10.0.0.1")` with `X-Forwarded-*` through `withHeader`, so `TrustedProxies` really runs |
| Another host | Refused, with a message. The test has one program, and must not take a foreign address for its own |
| At once | `par let` works with one browser. Each answer has its own cookies, and they are not merged |

### Cookies

The rules are those of [RFC 6265](https://www.rfc-editor.org/rfc/rfc6265) that a server can get wrong: `Path`, `Domain`, `Secure`, `Max-Age` before `Expires`, deletion, and the names `__Host-` and `__Secure-`. A refused cookie prints why: `refused the cookie __Host-session: it is Secure, and the page came over http`.

`SameSite` is **not** followed, and all cookies are always sent. A test of a forged form should show that the server refuses it even if the browser does not help. The list of public suffixes is left out too.

### Forms

- What was not filled in is sent as the page holds it: hidden inputs, ticked boxes, the chosen option, the words of a `textarea`.
- An unknown name, an option that is not offered, and a hidden field are refused. Whoever wants to forge a token uses `send`.
- A box is ticked with its value, usually `"on"`, and cleared with `""`.
- `required` and `maxlength` are ignored, because the server must check them itself.
- Not understood, and refused with a message: files, `multipart/form-data`, `formaction`, and a field outside of its form. Files can follow [RFC 0002](0002-uploads.md).

### The reader of HTML

It lives inside `wisp_testing` and is not public. It takes a page apart into opening tags, closing tags and text. It builds no tree, because forms and links cannot contain themselves. It knows comments, the four elements whose content is not markup (`script`, `style`, `textarea`, `title`), numbers of characters and six names such as `&amp;`. The prototype has 176 lines for it.

It does not belong in `html`, which only writes and whose users would carry it into their programs. It does not belong in the standard library either, where people would rightly expect all of the [HTML parsing rules](https://html.spec.whatwg.org/multipage/parsing.html).

**There are no selectors.** `shows`, `click` and `submit` cover what the three applications check. For the rest there is `body().contains("<li>…")`.

### What a failure shows

Finch's `precondition` takes no message, and `#expect` shows at most 256 bytes of a value. But `finch test` keeps what a test prints, and shows it only if something in that file failed. So the browser **prints a line for each request**, and also the text of every answer from 400 up:

```text
GET https://site.test/broken -> 500
500 the nest fell down
… #expect(….status() == 200) failed
  ….status() was 500
```

So a plain `#expect(page.status() == 200)` shows the body as well, and no second way to assert is needed. `shows` prints the text of the page when it answers false. The reason of a 5xx is hidden as always. Give the browser `kernel.exposingFaults()` to see it.

Steps that cannot go on, such as a form that is not there, print the reason and trap. They do not answer with a `Result`: **a test that returns `.err` passes today**, so a `?` would hide the failure.

### Sockets

`refusal` needs no network. A conversation does, since `http.UpgradedSocket` holds a real socket. `talk` listens on a free port of `127.0.0.1` and connects to it. In between it puts the browser's own `Host`, `Origin`, cookies and address into the opening request, so `TrustedHosts` and the check of the origin see `site.test`.

### Time

`MovingClock` is a class over an `Atomic`, so all who hold it see it move. It needs what the parts of `wisp` have already: `withClock`. Two gaps remain:

- **`wisp_queue` asks the machine for the time** (`queue.finch:178`). A job with `Terms.after(milliseconds: 60_000)` cannot be made due in a test. `JobQueue` needs `withClock` too.
- A program must let its tests pass a clock in. That stays in the program.

### Where it goes

| | |
| --- | --- |
| `wisp_testing` | `Browser`, `Page`, `MovingClock`. Depends on `wisp` only |
| `wisp_queue` | `JobQueue.withClock` |
| The program | A function that builds the kernel from a database, a mailer and a clock, and signing up its people |

A crate, and not a part `wisp.testing`: a part could be imported by the program and would then be in it. `finch check` refuses a development dependency in ordinary code. The core keeps importing no part.

**The price:** `wisp` cannot use it for its own tests, because Finch refuses circles between packages, also through `[dev-dependencies]`. Its tests of single layers stay as they are.

### What the standard library should do

| | Wanted elsewhere | One right behaviour | Only possible there |
| --- | --- | --- | --- |
| A clock that a test moves, beside `datetime.FixedClock` | Yes. `wisp` and `wisp_cluster` each have one | Yes | No |
| A test that returns `.err` fails | Every test | Yes | **Yes** |
| A message for `precondition`, and the line of the caller | Every library | Yes | **Yes** |
| A jar of cookies for `http.Client` | Yes | Yes, RFC 6265 | No |
| Reading HTML | Yes | Yes, but large | No |

Only the first three are worth asking for now. The jar here can move there if somebody needs one for real requests.

## Drawbacks

- A new crate with about 650 lines, among them a reader that knows only a part of HTML.
- A value can be forgotten: whoever signs in and does not keep the page has a browser that is still signed out. The next check then usually answers 401, and the printed lines show the order.
- A library that prints is unusual. `finchc test` on a single file does not hold the output back.
- A trap names a line in `wisp_testing`, not in the test. The runner names the test.

## Rationale and alternatives

- **Do nothing.** Every application writes the fourth helper, and `wisp new` goes on teaching to split HTML.
- **A class or an actor with a jar inside.** Shorter for a long visit, and nothing can be forgotten. But two requests at once then change each other's cookies in an unknown order, and a stolen cookie needs a way to copy. Folio and roost both chose values by themselves.
- **Follow redirects by itself.** Shorter, but then a request that was sent to the sign-in page answers 200. It would also need a limit against circles.
- **Turn off `Csrf` in tests**, as others do. Then no test notices a form without its token.
- **Fill in by label instead of by name.** Closer to a person, and it finds inputs without a label. But `req.readForm` names fields, and so do its errors. One name for all is simpler.
- **Always use a real server.** Truer, and slower. It also brings ports, waiting and clocks that cannot be moved. `browser.mjs` in folio does that with real browsers.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **PhoenixTest** | [`visit` gives a session](https://phoenix-test.hexdocs.pm/PhoenixTest.html) that each step takes and returns. Buttons send "any hidden inputs and default data". Inputs are found by label | The same shape as here. Equal labels need `within` or a selector, so labels alone are not enough |
| **Phoenix.ConnTest** | [Recycles](https://phoenix.hexdocs.pm/Phoenix.ConnTest.html) the cookies into the next request by itself, and "may discard information if you are modifying the connection" | Hidden steps surprise. `page.browser` is visible |
| **Django** | [The client](https://docs.djangoproject.com/en/5.2/topics/testing/tools/) keeps cookies, has `force_login` and `follow=True`. It turns CSRF checks off, and does not follow the expiry of cookies | `signedIn` is `force_login`. The two omissions are what we do otherwise |
| **Laravel** | [CSRF is off in tests](https://laravel.com/docs/12.x/http-tests), and a test "should only make one request". `actingAs` sets the user | Global state makes the second request unsafe. Here a kernel is a value |
| **Rails** | [Redirects are followed by `follow_redirect!`](https://guides.rubyonrails.org/testing.html). [Forgery protection is off](https://guides.rubyonrails.org/configuring.html) in the test environment | One step at a time works in practice |
| **Capybara** | [Follows redirects by itself](https://github.com/teamcapybara/capybara/blob/master/README.md), and by default refuses a match that is not clear. The server's thread may not see the test's transaction | We refuse too. Only `talk` has a second task here |
| **Ktor** | [`testApplication`](https://ktor.io/docs/server-testing.html) runs without a web server, with the usual client. Cookies need a plugin | A default without cookies is one more thing to know |
| **Spring** | [`MockMvc`](https://docs.spring.io/spring-framework/reference/testing/mockmvc/vs-end-to-end-integration-tests.html) lists what "may catch you by surprise". [`RestTestClient`](https://docs.spring.io/spring-framework/reference/testing/resttestclient.html) has one API for mocks and for a real server | Say what is not like a browser. A second target can come later |

## Verification

- A table of cookies: for each, whether two addresses get it back. Ten rows exist in the prototype.
- Each kind of input: as the page holds it, filled in, and with a value that is not offered.
- Everything `html.Form` can write is read back, with random values that contain quotes, `&`, `<` and line breaks.
- Each refusal has a test in a process of its own, which looks for the message.
- The starter's tests get shorter and no longer look into HTML or `Set-Cookie`, or the design is wrong. In the prototype 59 lines became 49.

## Plan

1. `Browser` with cookies, `get`, `fetch`, `send`, `follow`, `keeping` and `json`. This alone replaces the helpers in folio and roost.
2. The reader, `submit`, `click`, `text` and `shows`. The starter moves its tests to `tests/`, and `wisp new` copies that folder and writes `[dev-dependencies]` (`starting.finch` lists the folders).
3. `signedIn` and `MovingClock`, and `withClock` for `JobQueue`.
4. `refusal` and `talk` for WebSockets.
5. *Finch:* report that a test returning `.err` passes. Ask for the clock and for a message in `precondition`.

## Unresolved questions

1. **Is the browser a value?** Recommended: yes. Old cookies, restarts and requests at once then need nothing special.
2. **May the browser print each request?** Recommended: yes. It is the only way in Finch today to show the body when a plain `#expect` fails.
3. **Are redirects followed only when asked?** Recommended: yes, one step for each `follow()`.
4. **A crate, although `wisp` itself cannot use it then?** Recommended: yes. Keeping it out of programs matters more.

## What was checked

- **Run, with the prototype:** the four tests of the starter, rewritten, against its real kernel with `Csrf` on and `Secure` cookies. Filling in each kind of input except files and `multiple`. The ten cookies. `signedIn`, and a session that ends when the clock moves. A letter sent by `drain`, whose link works for an hour. A socket that knows who calls, and one that is refused. Two requests at once. The seven failures print what is described here.
- **Run, about Finch:** a returned `.err` passes. `precondition` refuses a message. A circle through `[dev-dependencies]` is refused. `finch check` refuses the crate in ordinary code. A release build of the starter does not contain the text `wisp_testing`. A job due in a minute stays undone when the clock moves.
- **Measured:** hashing a password takes about 12 ms (ten in a row, one run, on this Mac). So `signedIn` saves steps more than time.
- **Read:** the linked pages, mostly as extracts. The defaults of Laravel and Rails were read in the sources of their documentation.
- **Not tried:** the refusals of `multiple`, `formaction` and fields outside of a form, `HttpsRedirect` behind a proxy, random input for the reader, `JobQueue.withClock`, and folio or roost with the new crate.

## What was built

`Browser`, `Page`, `ChosenFile` and `MovingClock`, in `wisp_testing` with its README, and `JobQueue.withClock`. The starter's tests are in `tests/site.finch`, which `wisp new` copies, and roost's in `apps/roost/tests/site.finch`. Otherwise than above:

- **There is no token to forge.** `Csrf` is gone, so a test of a forged form sets another `Origin` with `withHeader`. A socket gets the page's `Origin` as well. The first version put its own in place of the one that the test had set, and a test in roost noticed.
- **Forms with files are sent**, as `multipart/form-data`: `submit(…, files: ["photo": [file]])`. So are `multiple` (`choosing:`), `formaction` and a field outside of its form, which were left out above.
- **`signedIn` takes a `StoredLogin`**, as `Sessions.signIn` does by now.
- **`json()` ignores fields that the type of the test does not have.** A test names what it looks at, and roost's list of rooms has one field more.
- **`refusal(ofSocket:)` is nil only if the socket opens.** An address without a socket gives the 404.
- **Folio keeps its own `Browser`.** Its scenarios stand in `src` and share helpers, and a helper there cannot name a development dependency. Each file in `tests/` is a program of its own, so moving them would copy the helpers. That is a wish for Finch: code in `*_tests.finch` should count as test code.
- **The reader of HTML got random input**, 3,000 pages of loose marks, and everything that `html.Form` writes comes back, also when it looks like markup. A table of odd pages found two mistakes: `</textareas>` ended a `<textarea>`, and an `<option>` without an end tag took the words of the next.
- **`MovingClock` is gone.** Finch has the same as `datetime.ManualClock` by now.
- A test that returns `.err` fails by now, and `precondition` still takes no message.

The four questions were built as recommended.

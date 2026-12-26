# wisp_testing

Visits a program as a browser would, without a network and with nothing faked. Cookies are kept, redirects can be followed, and a form is sent as the page shows it.

```toml
[dev-dependencies]
wisp_testing = { workspace = true }
```

```finch,ignore
@Test
func aWrongFormComesBack() {
    let page = wisp_testing.Browser.new(kernel).get("/").submit(["bird": "Wren", "place": " "])
    #expect(page.status() == 422 && page.shows("is required"))
    // "Wren" is still in the form, so only the place is missing.
    #expect(page.submit(["place": "Bath"]).follow().shows("Wren in Bath"))
}
```

Put such tests in `tests/`, where they use the program through its public functions. In `src`, only a function marked `@Test` may name the package, and not a helper beside it.

## Pages

| | |
| --- | --- |
| `get("/")` | Opens a page |
| `fetch(.post, "/api/rooms", room)` | Asks as a script would, with JSON |
| `send(request)` | Any `http.Request`, also one that no page would send |
| `page.follow()` | Goes where a redirect points, one step at a time |
| `page.click("Edit")` | Follows the link with these words |
| `page.text()`, `shows("…")` | What a person reads, with single spaces |
| `page.body()`, `status()`, `header("…")` | What was sent |
| `let room: Room = page.json()` | The answer as a value. Fields that `Room` does not have do not matter |

`submit` fills in fields by their `name`, and sends the others as the page holds them, hidden ones too:

```finch,ignore
page.submit(["name": "Ada", "news": "on"], choosing: ["tags": ["a", "b"]])
page.submit(["bird": "Wren"], files: ["photo": [wisp_testing.ChosenFile.new("a.gif", bytes, type: "image/gif")]])
page.submit([:], to: "/save", pressing: "Publish")      // for a page with several forms or buttons
```

It does only what a person could do. A name that is not there, a hidden field and an option that is not offered end the test and say why. `required` and `maxlength` are not looked at, since the server must check them itself.

**A failed test shows each request**, and the text of each answer from 400 up. For the reason of a 500, give the browser `kernel.exposingFaults()`.

## People

**A browser is a value**, and `page.browser` is the browser after the request. An old value has not heard the news, like a thief with a copied cookie:

```finch,ignore
let changed = ada.fetch(.post, "/api/account/password", wish)
#expect(changed.browser.fetch(.get, "/api/me").status() == 200)
#expect(ada.fetch(.get, "/api/me").status() == 401)
```

- `browser.signedIn(sessions, as: login)` begins a session without the password. `login` is the `StoredLogin` that `sessions` finds for that account.
- `browser.visiting(kernel)` is the same browser after a restart.
- `browser.from("203.0.113.9")` connects from there, and `withHeader("Authorization", "Bearer …")` goes with every request.
- `Browser.new(kernel, at: "http://localhost:8080")` says where the program believes to be. Without it, that is `https://site.test`.
- `browser.refusal(ofSocket: "/room")` is the answer instead of a socket, or nil if it opens. `browser.talk("/room") { line in … }` holds a conversation, over a port of this machine.

## Who may do what

`walk` visits every route of the program as several people, and compares the answers with a table:

```finch,ignore
// Nobody, somebody else, and the owner.
func rows() -> [(String, [Int])] {
    [
        ("GET /api/rooms/{code}", [401, 200, 200]),
        ("DELETE /api/rooms/{code}", [401, 404, 204]),
        ("WS /m/{code}/socket", [401, 101, 101])
    ]
}

@Test
func everyRouteAnswersEachCallerAsItShould() {
    let wrong = wisp_testing.walk(rows()) { () in
        // Made anew for each row, since whoever is let in changes things.
        return wisp_testing.Scene.new([("nobody", nobody), ("bob", bob), ("the owner", ada)])
            .param("code", room.code, missing: .some("aaa-aaaa-aaa"))
    }
    for each in wrong { print(each) }
    #expect(wrong.isEmpty)
}
```

```text
no row for GET /api/rooms/{code}/people
DELETE /api/rooms/{code}: bob got 204 and not 404
DELETE /api/rooms/{code}: bob can tell that it exists, by a 404 that differs from the 404 if it is missing
```

- **Write down what should be, and not what the program answers.** `routes` of `wisp_cli` lists the routes.
- Requests have the body `{}`, so a 422 usually means that somebody came in. A program tests its 201 elsewhere.
- Put the owner last, because the callers come one after the other. Somebody has to get in on each row, so the scene needs a real picture for a route with pictures.
- It cannot see rights that depend on the body, messages in an open socket, or what somebody reads in a 200, such as a list with the rooms of others.

`folio` has [a table with six callers](../../apps/folio/tests/access.finch).

## Time, letters and jobs

Give one `datetime.ManualClock` to the browser and to what the program builds, with `withClock`. `clock.advance(time.Duration.seconds(3601))` moves it for all of them. `queue.withClock(clock)` makes jobs due that way, and `queue.drain(…)` does them when the test wants it. `wisp_mail.MemoryMailer` keeps the letters.

## What is not as in a browser

- `SameSite` does not hold cookies back, and a request can come from anywhere (`withHeader("Origin", …)`). A test should show that the server refuses by itself. `Path`, `Domain`, `Secure`, the names `__Host-` and `__Secure-` and the end of a cookie count, and a refused cookie is printed with the reason.
- No script runs, and no page of another host is opened.
- The answers of requests at the same time are not merged into one browser.
- `text()` knows nothing of style sheets, so it also shows what they hide.

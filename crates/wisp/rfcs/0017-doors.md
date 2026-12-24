# RFC 0017: Doors, or permission checks that cannot be forgotten

**Status:** Accepted on 24 December 2026 and implemented on the same day. *What was built* at the end says what came out otherwise. *Today* means `40c53bb` with the Finch installed on 24 December 2026. The examples are parts of programs that were compiled and run outside this repository. They are marked `ignore` because they do not stand alone.

## Summary

In `wisp` a handler can forget to ask whether its caller may do something, and nothing notices. Folio solved this for itself: its handlers never hold the database. They ask a **door**, which refuses the caller or answers with a value that can do only what that caller may.

I tried to turn the door into a type of the framework. It compiles, but adds nothing: the safety comes from private fields and from what a handler is given, and only the application decides those. So this proposes three smaller things:

1. **A test helper, `walk`.** It sends each route of the kernel several callers and compares the answers with a table. A route without a row fails.
2. **The door as a documented pattern**, not as an API.
3. **A `Policy` that fits into a door:** `authorize` takes a person and not a request, and `RequireAbility` goes.

```finch,ignore
// nobody, somebody else, the owner
("GET /api/rooms/{code}", [401, 200, 200]),
("DELETE /api/rooms/{code}", [401, 404, 204]),
```

## Motivation

**Forgetting is silent.** Roost closes a room with a query that names the owner ([rooms.finch:85](../../../apps/roost/src/storage/rooms.finch#L85)). I removed that one line, `.filter(Room.owner.equals(owner))`, from a copy. It still compiles, and then anybody who is signed in can close any room whose link they have. Roost happens to have a test for this route. Nothing makes it have one for the next.

The database is not the only power. The handler also holds the hall, and `hall.end(code, …)` ends a call without asking who wants that ([rooms_api.finch:49](../../../apps/roost/src/web/rooms_api.finch#L49)). It is right only because it stands below the query.

**`Policy` does not help with this, and its own example tells too much.** `authorize` answers `Void`. The handler had the bird before it asked, and still has it if it never asks. The comment at the top of [policy.finch](../src/auth/policy.finch) is also easy to follow into a leak: look the thing up, then ask. For a room that may be closed only by its owner:

| `DELETE` as | A room that is there | One that is not |
| --- | --- | --- |
| nobody | 401 | 404 |
| somebody else | 403 | 404 |

So a stranger without an account learns which rooms exist.

**`RequireAbility` looks everything up twice.** It finds the thing, decides, and throws it away ([policy.finch:95](../src/auth/policy.finch#L95)). The handler must find it again, and may find another one, or use another parameter.

**Nobody uses any of it.** Outside its own tests, `Policy`, `RequireAbility`, `RequireRole` and `RequireAnyRole` have no user in this repository.

**What works is written by hand.** Folio's doors have 107 lines ([doors.finch](../../../apps/folio/src/admission/doors.finch)), and its walk over the routes 82 ([access_tests.finch](../../../apps/folio/src/scenarios/access_tests.finch)). The walk is useful to every program, and little in it is about documents.

## Guide-level explanation

### A door

Give the web layer a `Doors`, and neither the database nor anything else that can do harm. This is roost, rewritten in a copy:

```finch,ignore
pub struct Doors {
    let store: storage.Store
    let hall: live.Hall
}

impl Doors {
    /// The room `{code}`, for everybody who is signed in and has its link.
    pub func visitor(_ req: wisp.Request) -> Result<Visited, wisp.Abort> { … }
    /// The room `{code}`, for its owner. To others it does not exist.
    pub func host(_ req: wisp.Request) -> Result<Hosted, wisp.Abort> { … }
}

/// A room of the caller's own.
pub struct Hosted {
    let room: storage.Room
    let behind: Doors
}

impl Hosted { pub func close() -> Result<Void, wisp.Abort> { … } }
```

A handler goes through a door in its first line:

```finch,ignore
func close(_ req: wisp.Request) -> wisp.Reply {
    let room = self.doors.host(req)?
    room.close()?
    return wisp.noContent()
}
```

Without that line there is nothing to call. Neither can it take the wrong door, or go around it:

```text
error[E0358]: type `Visited` has no method `close()`
error[E0339]: field `store` of struct `Doors` is private
error[E0364]: synthesized initializer of `Doors` is module-private
```

Five rules make it work:

- **The doors are a module of their own**, and the fields of what they hand out are private. A `pub` field with the database in it undoes everything.
- **Everything with power is behind them**: the database, open rooms, mail.
- **First who, then what, then whether.** Otherwise the 401 and the 404 of the table above come back.
- **To whoever may not even look, a thing does not exist.** Answer 404, in the same words as for one that is missing. 403 is for those who can see it anyway.
- **The write repeats the condition.** A value says what was true when the door opened. `Hosted.close` still deletes only a room of that owner, so a room that is gone gives 404 and no harm.

### The walk

```finch,ignore
@Test
func everyRouteAnswersEachCallerAsItShould() {
    let wrong = wisp_testing.walk(rows()) { () in
        let site = site()
        let (ada, bob) = (somebody(site, "ada"), somebody(site, "bob"))
        _ = ada.ask(.post, "/api/rooms", #"{"title":"Standup","isOpen":false}"#)
        return wisp_testing.Scene.new(site.kernel)
            .caller("nobody", dressed(Visitor(site: site)))
            .caller("bob", dressed(bob))
            .caller("the owner", dressed(ada))
            .param("code", codeOf(ada), missing: .some("aaa-aaaa-aaa"))
    }
    for each in wrong { print(each) }
    #expect(wrong.isEmpty)
}
```

`rows()` has one row for each route, with a status for each caller. `dressed` adds the cookie of that person to a request. What it reports, each seen in a run:

```text
no row for GET /api/rooms/{code}/people
DELETE /api/rooms/{code}: bob got 204 and not 404
DELETE /api/rooms/{code}: bob can tell that it exists. It answers 404, and 404 if it is missing
```

The last one comes from a refusal in other words than for a missing room.

**It needs no doors.** Roost as it is today passes the same table, and fails it without the line about the owner. That is why this part comes first.

## Reference-level explanation

### `walk`

```finch,ignore
pub func walk(_ rows: [(String, [Int])], _ scene: () -> Scene) -> [String]

impl Scene {
    pub static func new(_ kernel: wisp.Kernel) -> Scene
    pub func caller(_ name: String, _ dress: (http.Request) -> http.Request) -> Scene
    pub func param(_ name: String, _ there: String, missing: String? = nil) -> Scene
}
```

- **The routes are those of `kernel.routes()`**, sockets included, where `WS` stands for the method and 101 for being let in. A route without a row is wrong, and so is a row without a route.
- **The scene is made anew for each row**, because whoever is let in changes things. Within a row the callers come in the order of the scene. Put the owner last.
- **Requests have the body `{}`.** For most routes a 422 then means "came in". To see a 201, a program tests that route by itself.
- **A missing thing must look the same.** If a caller gets 401 or 404, the same request with the `missing` value has to give the same status and the same body. A 403 in the table says that this caller may know.
- **A row in which everybody gets 401, 403 or 404 is wrong**, since it does not show that the right person comes in. This also catches a caller without the token that `Csrf` wants.
- It answers with all complaints, and does not stop at the first.
- For a missing row it does not say what the route answered. Otherwise a hole would be copied into the table.

What it cannot see: files and pages that global middleware answers, since they are no routes. Rights that depend on what is in the body. Messages in an open socket. What a wrong caller reads in a 200, such as the number of people in a room. How long an answer takes.

It lives in `wisp_testing` of [RFC 0005](0005-testing.md), and needs nothing from the `Browser` there. A program that uses it can offer the cookies of a browser as `dress`.

### `Policy`

```finch,ignore
func authorize(_ user: wisp.Principal?, _ action: Self.Action, on resource: Self.Resource) -> Result<Void, wisp.Abort>
```

It takes `req.principal` instead of `req`, so jobs, commands and messages in a socket can use it too. Today those have `allows`, which answers only yes or no, or `decide`, which skips `before`: in my test it allowed somebody whom `before` had banned.

`RequireAbility` goes. `RequireUser` stays, as the first line for a whole group and to send people to a sign-in page. The comment at the top of the file shows a door, and says who comes first.

**A policy and a door are not two ways to do one thing.** A policy is the rule: may this person do that? It has no database, and a page can ask it whether to show a button. A door finds the thing, asks the rule, and hands out what follows from it. With two or three roles, as in roost and folio, the door needs no policy: `host` is one comparison. With many actions on one kind of thing, the door calls `authorize`.

**Roles or abilities?** A role in `Principal.roles` is text, and says something about a person and nothing about a thing. That suits "the staff pages". Whether somebody owns this room is a question for a door. Folio's `Role` is of the second kind: an enum, for one person and one document. `wisp` should not have a table of permissions.

### Without a request

**Jobs.** A job that acts for somebody saves who that is, and asks when it runs. The right may be gone by then. It cannot use the same `Doors`, which reads the caller from the request, and a door that takes any name must never be in the hands of the web layer. So the module has a second value, given only to the worker. In the copy of roost that is `Errands`, with `host(code, for: person)`. Both end in the same private function, so there is one rule. Work that nobody asked for, such as sweeping, gets a value of its own with just that.

**Commands** run as whoever may read the database file. They need no door.

**Sockets.** `doors.visitor(req)?` works in `Routes.socket`, and the value has a `converse` that runs the conversation. But a conversation can last for hours, and the door was asked once:

| | How it ends | When |
| --- | --- | --- |
| Folio | Each edit asks for the role of that moment. A change of access also calls [`recheck`](../../../apps/folio/src/live/document.finch#L292) | At once |
| Roost | The page's task looks every five seconds whether the session goes on ([talk.finch:17](../../../apps/roost/src/live/talk.finch#L17)). Closing a room ends its call | Within five seconds, or at once |

Asking the door again with the same request is not enough: `req.principal` is from when the socket opened, so a session that has ended goes unnoticed. The guide says: ask again before each message that changes something, and tell open sockets when rights change. `wisp` does not know when that is, so it stays in the application.

### Rows of one person

`wisp_orm` needs nothing. A query is a value, so `Member` can begin each one with `Room.query().filter(Room.owner.equals(id))`, in one private function. Nor does the standard library: who may do what is a matter of taste, and here it is about web applications.

## Drawbacks

- The most important part is a pattern. Whoever does not follow it gets no error, only the walk.
- **A door costs lines.** In the copy of roost, `rooms_api.finch` went from 63 to 42, and `doors.finch` has 101. For a program with three routes that is too much, and the guide should say so.
- A door with a wrong rule is wrong everywhere. The compiler checks that somebody asked, not that the answer is right.
- The table has to be kept by hand, and people may write down what the program does instead of what it should do.
- A row where even the owner gets 404 is refused, so a scene has to make a real picture for a route with pictures.

## Rationale and alternatives

- **Do nothing.** Folio is safe already and roost has its tests. But both had to find this out, and `wisp` has a `Policy` that suggests less.
- **Only the documented pattern.** This was close. It costs nothing, and it is the part that makes a mistake impossible. But it says nothing to programs that do not use it, and does not show that a rule is right. The walk does both.
- **A type `Door<Access>`**, with a function that puts a door before a handler: `.delete("/rooms/{code}", host.then { req, room in … })`. It works today, for pages and sockets alike, and a door can be made from a policy (which needs `where P.Action: Send`). Folio has this shape four times. But `let room = doors.host(req)?` does the same with an ordinary function and `?`. The type is not what protects: with it, a handler can still hold the database. It would be a name for a closure, and a second way to write each route.
- **A parameter of the handler that the framework fills in**, as in Rocket and axum. The type of the parameter would have to find the database by itself, in something hidden in the request or the kernel. A door is simply given it.
- **A kernel that refuses to start if a route has no door.** It could check only that a name was given, and soon many doors would be called "anybody".
- **A check afterwards that somebody asked.** By then the room is closed.
- **A filter that each query of a model gets by itself.** It needs a hidden "current user", which `wisp` avoids. Jobs have none, and the way around it is what people then forget.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Phoenix 1.8** | Generated functions take a [scope](https://phoenix.hexdocs.pm/scopes.html) as their first argument, against broken access control. Messages between pages are scoped too | Nearest to a door. But the function has to use its argument, and one that ignores it compiles |
| **Pundit** | [`verify_authorized`](https://github.com/varvet/pundit#ensuring-policies-and-scopes-are-used) in an `after_action` raises if nobody asked. The README says it is not "some kind of failsafe mechanism". `authorize` returns the record | It reports after the work was done, and `skip_authorization` silences it. A test is the better place |
| **Laravel** | Policies, [`denyAsNotFound`](https://laravel.com/docs/12.x/authorization), and [`authorizeResource`](https://laravel.com/docs/10.x/authorization) for seven named methods. New projects [no longer have it](https://larasec.substack.com/p/security-tip-laravel-11s-controller) in their base controller | A fixed list of methods does not cover the eighth. Our `.hide` is the same good idea as `denyAsNotFound` |
| **Django** | Four [permissions for each model](https://docs.djangoproject.com/en/5.2/topics/auth/default/), kept on the user once read. For single objects there is ["no implementation"](https://docs.djangoproject.com/en/5.2/topics/auth/customizing/) in the core | Text about kinds of things does not answer "this room" |
| **django-guardian** | A row for each permission on each object. Rows of deleted objects [stay behind](https://django-guardian.readthedocs.io/en/stable/userguide/caveats/), and the advice for speed is to use foreign keys | Ownership belongs in the thing's own row |
| **Rails** | The guide recommends [`@current_user.projects.find(id)`](https://guides.rubyonrails.org/security.html) over `Project.find(id)`. With `default_scope`, [`unscoped` drops every filter](https://pentesterlab.com/blog/killing-idors-in-rails) at once | Begin at the person. Do not hide the filter |
| **Spring** | Rules in annotations. ["Unannotated methods are not secured"](https://docs.spring.io/spring-security/reference/servlet/authorization/method-security.html), and checking the result afterwards is not recommended for methods that write | Forgetting is the default. Ask before the work |
| **Rocket** | A guard that only the framework can make is a ["type-level proof"](https://rocket.rs/guide/v0.5/requests/#request-guards), recommended for all access to data | The same thought as a door: functions want the proof as an argument |
| **axum** | An [extractor](https://docs.rs/axum/latest/axum/extract/index.html) can refuse a request before the handler runs | A handler that leaves it out compiles, if it has the database through `State` |
| **Capabilities** | Whoever holds a reference may use it, and nobody can make one up *(from memory)*. ["Parse, don't validate"](https://lexi-lambda.github.io/blog/2019/11/05/parse-don-t-validate/) says it of data: a check that returns nothing forgets what it learned | `Policy.authorize` returns nothing. A door returns what it learned |

## Verification

- For `walk`: a missing row, a row too many, a wrong status, a wrong number of callers, a path without a value, a row in which nobody gets in, a refusal in other words. For pages and for sockets.
- Changes to roost that remove one check each. Every one has to fail the table, or be in the list of what it cannot see.
- Folio's `everyDocumentRouteHasARule` rewritten with six callers finds the same, in fewer lines. If not, the helper is wrong.
- `Policy.authorize` applies `before` for a person without a request.

## Plan

1. `walk` and `Scene`, in `wisp_testing`. If RFC 0005 is not accepted, in a small crate of its own.
2. `Policy.authorize` takes a person. `RequireAbility` goes. The comment in `policy.finch` asks who comes first.
3. A page "Who may do what", in a `README.md` that `crates/wisp` does not have yet: the five rules, roost's rooms as the example, jobs and sockets. The starter has no accounts, so the pattern waits there until it does.

## Unresolved questions

1. **Is there no `Door` type?** Recommended: yes, none. A function that answers with a `Result` is enough.
2. **Does the table hold a status for each caller, and not a least role?** Recommended: yes. Not every program has roles in an order, and 403 or 404 is a decision worth writing down.
3. **Does `RequireAbility` go?** Recommended: yes. Nobody uses it, and `routes.use("name") { req, next in … }` can do the same.
4. **Do `RequireRole` and `RequireAnyRole` stay?** Recommended: yes. They guard a whole group, where there is no single thing to hand out.

## What was checked

- **Run, on a copy of roost:** its rooms and its socket behind doors, with all 31 tests it had. The table of 13 routes and three callers, on the rewritten copy and on roost as it is. Every complaint that `walk` can make, each seen at least once. Four changes, each reported: the owner's check removed in either version, other words in a refusal, a new route. A job that asks again, and a value that outlived its room. The three ways around a door shown above, which do not compile.
- **Run, in a small program:** `Door<Access>` for a page and a socket, and from a policy. The leak in the table above. `decide` without `before`.
- **Run, on a copy of `wisp`:** `authorize` with a person and without `RequireAbility`. The other tests pass.
- **Not done in the copy:** `accounts_api.finch` still holds the database, since signing in has no caller yet. Folio keeps such things behind its doors as well.
- **Read:** the linked pages, mostly as extracts. The sentence about axum and `State` is my conclusion.
- **Not tried:** `walk` on folio, with `Csrf`, or together with `wisp_testing.Browser`.

## What was built

`walk` and `Scene` in `wisp_testing`, `Policy.authorize` with a person, and the page "Who may do what" in [`crates/wisp/README.md`](../README.md), whose example is a test in `crates/wisp/tests/doors.finch`. `RequireAbility` is gone. Otherwise than above:

- **A caller is a `Browser`** of RFC 0005, and not a function that dresses requests: `Scene.new([("nobody", nobody), ("the owner", ada)])`. The kernel is that of the first one.
- **What differs in every answer is left out of the comparison**: the id of the request, and the two values of the address, which a page may repeat.
- **An answer without an end does not hold the walk up**, since only the status of pieces is looked at.
- **Two rows for one route are wrong**, and so is one for `{path...}` without a value.

**Folio's table has all of its 39 routes and six callers**, where the old test had the 16 that are about a document. It was written down before the first run, and one row was wrong: the empty body takes a link away, and is no mistake. It is in `apps/folio/tests/access.finch` and takes about 7 seconds, since each row makes six accounts with their passwords.

**Changes that take a check away**, each made and undone: the line about the owner in roost's `closeRoom`, and folio's `owner` door letting viewers in, which was reported on all five routes behind it. One was not found: without its line about the owner, the list of rooms shows those of everybody. That is a 200 with too much in it, as said above, and roost has a test of its own for it. A handler of folio with the wrong door did not compile.

The four questions were built as recommended. Roost keeps its handlers as they are, since its table and tests hold them.

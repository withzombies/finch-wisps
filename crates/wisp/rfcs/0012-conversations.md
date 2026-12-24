# RFC 0012: Conversations over a socket

**Status:** Accepted on 24 December 2026 and implemented, see the end. *Today* means `90d5b11` with the Finch installed on 24 December 2026. The examples ran against a prototype outside this repository. 

**Moved since:** `converse`, `Talk`, `Outbox` and the rest are in the module `wisp.sockets` now, so `wisp.converse` below is `sockets.converse`.

## Summary

`Routes.socket` hands a program a raw connection. Folio and roost each built the same thing on it, with the same mistakes. This proposes `wisp.converse`: typed messages in both directions, one writer, and one way to end.

```finch,ignore
.socket("/chat") { req in
    let who = req.user()?
    return wisp.converse(req, terms, stillAllowed: { sessions.stillHolds(req) }) { (talk: wisp.Talk<FromPage, ToPage>) in
        guard case let .some(.hello(name)) = talk.first(withinMs: 10_000) else { return .err(wisp.Abort.badRequest("say hello first")) }
        _ = talk.outbox.push(.welcome(name: name))
        while let message = talk.next() { … }
        return .ok(())
    }
}
```

A conversation ends as a request does, with an `Abort`. `wisp` turns it into a closing code that tells the page whether coming back helps. **Rooms, topics and presence are not proposed.** The documentation should show a room in 15 lines instead.

## Motivation

**The same code twice.** Both applications have a writer that empties an `Outbox`, a reader that decodes and refuses, a `refuse`, and the same order at the end ([session.finch:56](../../../apps/folio/src/live/session.finch#L56), [talk.finch:115](../../../apps/roost/src/live/talk.finch#L115)). The mistakes are the same too, or differ by accident:

| What happens today | Where |
| --- | --- |
| **A message that cannot be encoded is skipped.** The page gets the messages around it and then code 1000. Nobody hears of it | [session.finch:84](../../../apps/folio/src/live/session.finch#L84), [talk.finch:222](../../../apps/roost/src/live/talk.finch#L222) |
| **The refusal after a silent greeting never arrives.** `withTimeout` cancels `receive`, and that ends the connection. The `send` after it gives `.err(.closed)`, and Chrome shows 1006 | [talk.finch:38](../../../apps/roost/src/live/talk.finch#L38) |
| A silent page may stay for ever if it answers pings | folio has no limit for the greeting |
| **A page that said too much stays as a ghost.** It is read slowly, and its goodbye waits behind the rest. After 300 messages at once it was gone 26 s after it had closed | [talk.finch:146](../../../apps/roost/src/live/talk.finch#L146) |
| **Code 1000 means everything**: refused, too slow, finished. So the reason travels in a message `refused`, and folio's page looks for the words "no longer" in it | [Connection.elm:97](../../../apps/folio/client/src/Connection.elm#L97) |
| "The server has a problem, please try again" is a `refused` too, after which the page does not try again | [talk.finch:60](../../../apps/roost/src/live/talk.finch#L60) |

A new user of `wisp` will probably also miss that a route's guard is asked only once, when the socket opens.

## Guide-level explanation

### Messages and terms

Messages are two enums, `Decode` for what the page says and `Encode` for what it hears. Name them once with `pub typealias Talk = wisp.Talk<FromPage, ToPage>`. Finch cannot guess them from the block.

```finch,ignore
let terms = wisp.Terms(largest: 100_000, behind: 500, pace: .some(wisp.Pace(atOnce: 40, aSecond: 10)))
```

`largest` is in bytes and `behind` in messages. **Both must be given**, since only the application knows them.

- `talk.first(withinMs:)` is the greeting, an ordinary message with a time limit. `talk.next()` is the next message, or nil once the conversation is over, **for whatever reason**. What stands after the loop always runs. Leave the room there.
- `talk.outbox` is the `Outbox` of today. Give it to a room. Anyone may push, and nobody waits.

### Ending it

Return `.err(abort)` from the block, or close the outbox from anywhere else:

```finch,ignore
guest.news.close(wisp.Abort.forbidden("the host has removed you from the room"))
```

What was pushed before still goes out, and the first reason counts. There is no message `refused` any more, because the closing frame carries the reason.

### What the page does

```js
socket.onclose = ({ code, reason }) => {
  if (code === 1009 || (code >= 4000 && code < 5000)) return stop(code, reason);
  setTimeout(open, delay * (0.5 + Math.random()));
  delay = Math.min(delay * 2, 10_000);
};
```

| Code | When | Come back? |
| --- | --- | --- |
| 4400 to 4499 | An `Abort` with status 400 to 499: 4400 not understood, 4401 signed out, 4403 not allowed, 4410 gone | **No** |
| 1009 | A message was too large (413) | **No** |
| 1013 | 408, 429 or 503: silent at the greeting, too many messages, fell behind, server busy | Yes |
| 1011 | Any other 5xx. The reason is only logged | Yes |
| 1001 | The server stops. Finch sends this | Yes |
| 1000 | `.ok`, or closed without a reason | Yes |
| 1006 | The browser's own code for a lost connection | Yes |

**Only an explicit no keeps a page away.** 1000 is not one, since proxies send it too. A page that is finished knows so from a message, and closes the socket itself. One case stays: if the opening request is refused, as by `RequireUser`, browsers give 1006 and hide the status. The page has to ask over HTTP, as [call.js:197](../../../apps/roost/client/public/call.js#L197) does.

### A room

```finch,ignore
actor Room<News: Send> {
    var seats: [Int: wisp.Outbox<News>] = [:]
    var count: Int = 0
}
impl<News: Send> Room<News> {
    func enter(_ outbox: wisp.Outbox<News>) -> Int {
        self.count += 1
        self.seats[self.count] = outbox
        return self.count
    }
    func leave(_ seat: Int) { self.seats = self.seats.removing(seat) }
    func tell(_ news: News, except seat: Int? = nil) {
        for (each, outbox) in self.seats { if seat != .some(each) { _ = outbox.push(news) } }
    }
}
let seat = room.enter(talk.outbox)
while case let .some(.say(text)) = talk.next() { room.tell(.said(text: text), except: .some(seat)) }
room.leave(seat)
```

Whoever is in `seats` is present. A message sent while a page is away is gone. If that matters, save it first and let the page say in its greeting what it has, as folio does.

### A test

```finch,ignore
_ = wisp_testing.rehearse(terms, stillAllowed: { .ok(()) }, chat) { page in
    page.say(.hello(name: "mallory"))
    #expect(page.ended() == (4403, "you may not come in"))
}
```

## Reference-level explanation

### What happens when

| | |
| --- | --- |
| **A message cannot be read**, or is binary | 4400, "this page is out of date, please load it again". Skipping it would lose something without a word |
| **A message cannot be encoded** | 1011. Its error goes to the log. Later messages are not sent |
| **A slow reader** | `behind` messages may wait. One more closes the outbox with 1013. Use `push(_:over:)` for news of which only the latest counts |
| **A reader that takes nothing** | Its writer waits in `send`. Finch ends the connection when a ping cannot be sent and no byte has left for an interval |
| **No answer to pings** | Finch ends it after one to two intervals of 30 s. `next` answers nil. Without an answer to the closing frame it ends after one second |
| **Shutdown** | Finch sends 1001. The page answers, `next` gives nil, and what follows the loop runs. After `graceMs` the rest is cancelled |
| **An error in the handler** | `.err(abort)`, by the table of codes |
| **The sign-in ends** | `stillAllowed` is asked before the first message and then every 5 s. Its `Abort` ends the conversation |

**`stillAllowed` has no default**, so nobody forgets it. A public socket says `{ .ok(()) }`. It returns a `Result`, so a door ([RFC 0017](0017-doors.md)) fits as well as a session ([RFC 0009](0009-signing-in.md)). A program that keeps a list of its pages can also ring them at once with `outbox.close(…)`, as folio does.

Five seconds is roost's number. At 0.2 ms for a query ([RFC 0004](0004-cache.md)), 1,024 sockets cost about 4 % of one core. `Terms.lookEveryMs` changes it.

### Limits

- **Size.** A page is read into memory before anybody can judge it, so there must be one. The standard library has a limit, 8 MiB, but it counts **for both directions**. Roost takes 100 KB, and folio takes 2 MiB and sends up to 8. So `wisp` checks after reading, until Finch has a limit for incoming messages alone.
- **Pace.** Without one, a page was heard 185,000 times a second, and a room passes each message on to everybody. A limit is therefore needed where one message becomes many. Without a room it is not, so `pace` is nil by default. `atOnce` must hold what a page collects while its line is stuck.
- **Too fast ends it with 1013**, instead of slowing down. That way there are no ghosts: the same 300 messages now end the conversation at the 41st.
- **How many sockets one account may open** is not solved here. It needs places held by key, which belongs to the RFC on allowances.

### Two tasks, and no others

`converse` runs the block in the connection's own task. Beside it stand a writer and a task that asks `stillAllowed`. Both are children of a scope and are over when `converse` returns. An idle conversation took 150 KB, against 110 KB for a bare socket. The order at the end is fixed: the block returns, the outbox closes, the writer sends what is left and then the closing frame, the page answers.

### Signatures

```finch,ignore
pub func converse<In: Decode, Out: Encode & Send>(
    _ req: Request, _ terms: Terms, stillAllowed: (() -> Result<Void, Abort>) & Send,
    _ talk: (Talk<In, Out>) -> Result<Void, Abort>
) -> Result<http.UpgradeReply, Abort>
impl<T: Send> Outbox<T> {
    pub func close(_ why: Abort)   // new, beside close()
    pub func why() -> Abort?       // new, for tests of a room
}
impl Request { pub func whenClosed(_ body: ((Closing) -> Void) & Send) }
```

`whenClosed` is for `AccessLog`, which today logs a socket only when it opens. It gets the code, the full reason and how many messages were heard. After a shutdown it says 1000 and not 1001, since Finch does not tell. A closing frame has room for a reason of 123 bytes, so a longer one is cut between characters.

Below `converse` is `hold`, which does the same over a `Wire`: three functions that hear, say and end. `wisp_testing` ([RFC 0005](0005-testing.md)) builds one in memory. Its `rehearse` needs `Encode` and `Decode` on both enums. That also shows that each message survives JSON. Its `talk` over a real port remains for the opening request.

### Where it goes

| | Wanted elsewhere | One right behaviour | Only possible there |
| --- | --- | --- | --- |
| `converse`, codes, `Terms` | Servers only | No, the codes are ours | No |
| **A limit for incoming messages alone** in `AcceptOptions` | Any server | Yes | **Yes** |
| How the connection ended, 1001 included | Any server | Yes | **Yes** |

The first stays in `wisp`, in the core, since it needs `Abort`, `Outbox` and the trail. The other two belong in the standard library. Finch's coming defaults that are structs would allow `pace: Pace = …`, but nothing here needs them. **In the application stay**: the messages, the numbers in `Terms`, who may come in, rooms, and coming back in the page.

### Rooms, topics and presence

The comparison proposed a small `Hub`. I looked for somebody who would use it and found nobody:

- **Folio's `Document`** checks, saves and then tells, in one turn. It sends some news to all but one, and other news to each by role.
- **Roost's `Room`** has two lists, inside and at the door. It tells hosts other things than guests, and each page which pictures it gets.

Both need the list of seats inside the actor that decides. A hub beside it would be a second list, which can disagree with the first. What they share is one loop: [document.finch:336](../../../apps/folio/src/live/document.finch#L336) and [room.finch:357](../../../apps/roost/src/live/room.finch#L357).

**Over several servers** folio uses the `Roster` of `wisp_cluster` for presence. It keeps only the latest value for each key, which is right for "who is here" and wrong for "what was said". Roost runs on one server. A topic across servers would have to say what happens to messages while a link is down. Folio answered that with versions and a log, and no general library can answer it for others. So `wisp` shows the room above and points to `Roster`. A third application that only wants "tell everybody on this topic" would be a reason to look again.

## Drawbacks

- The page must know a rule about codes, and `wisp` has no client library that would do it.
- The reason of an end is now outside the typed messages. A page in Elm needs the closing event passed in through a port.
- `Outbox` learns about `Abort`. Until now it knew only its items.

## Rationale and alternatives

- **Do nothing.** Each program writes about 100 lines, and both we have got the greeting or the encoding wrong.
- **Callbacks** such as `onMessage` and `onClose`, or a trait. State then lives in fields, and `onClose` can be missed. A block that returns has neither problem.
- **`next()` answers with a `Result`.** Then each loop must decide what to do about a bad message, and both programs decided the same.
- **An enum for the ending**, instead of `Abort`. A second list of failures, and `orAbort()?` would not work.
- **Skip messages that a new version does not know.** Friendlier during an update, but an edit could vanish.
- **Run the route's middleware again** instead of `stillAllowed`. It counts requests and extends sessions, so it is not free of effects.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Phoenix** Channels | [At most once](https://phoenix.hexdocs.pm/channels.html). One [broadcast](https://phoenix.hexdocs.pm/Phoenix.Socket.html) ends all sockets of a user. The client [now reconnects after any close it did not ask for](https://github.com/phoenixframework/phoenix/blob/main/assets/js/phoenix/socket.js), 1000 included, "as the server, proxies and load balancers also close with 1000" | 1000 must not mean "stay away" |
| **Phoenix** Presence | [A tracker](https://phoenix-pubsub.hexdocs.pm/Phoenix.Tracker.html) with heartbeats and a CRDT, "eventually consistent". A silent server counts as down after 30 s | Presence over servers is a system of its own. `Roster` is our small one |
| **Django** Channels | Groups [silently drop](https://channels.readthedocs.io/en/latest/channel_layer_spec.html) messages over capacity. [`disconnect` may not run](https://github.com/django/channels/issues/1466) if `receive` raises, open since 2020. Layers in memory: ["Do Not Use In Production"](https://channels.readthedocs.io/en/latest/topics/channel_layers.html) | Cleaning up must not depend on an event. Here it is the line after the loop |
| **Action Cable** | [Missed broadcasts are gone](https://guides.rubyonrails.org/action_cable_overview.html). [`disconnect(reconnect: false)`](https://api.rubyonrails.org/classes/ActionCable/RemoteConnections.html) says whether to come back | The server has to say it. We say it in the code |
| **AnyCable** | Adds what is missing: [a short history to ask for again](https://docs.anycable.io/guides/reliable_streams), 100 messages or 300 s | People want it. But it is a cache, and folio's log is the full answer |
| **Laravel** Reverb | [A second server, and Redis to grow](https://laravel.com/docs/13.x/reverb). [Messages up to 10,000 bytes, rate limit off](https://github.com/laravel/reverb/blob/main/config/reverb.php) by default. Echo is its client | A default size suits one kind of program. We ask for the number |
| **Spring** with STOMP | [64 KB for a message, 10 s to send, 512 KB waiting, 60 s until the first message](https://docs.spring.io/spring-framework/docs/current/javadoc-api/org/springframework/web/socket/config/annotation/WebSocketTransportRegistration.html). Its simple broker is ["not suitable for clustering"](https://docs.spring.io/spring-framework/reference/web/websocket/stomp/handle-broker-relay.html) | The same four limits as here. It counts what waits in bytes, see question 4 |
| **Ktor** | [`sendSerialized` and `receiveDeserialized`](https://ktor.io/docs/server-websocket-serialization.html), nothing more. The page does not say what a wrong message does | Typed messages alone leave the hard part open |
| **Socket.IO** | [At most once](https://socket.io/docs/v4/delivery-guarantees). [1 MB, and 45 s to join](https://socket.io/docs/v4/server-options/). After a [disconnect by the server](https://socket.io/docs/v4/client-socket-instance/) the client stays away, after a network error it returns | The same two kinds of ending. One reason for "by the server" is too few |

## Verification

- Each row of the two tables has a test, with `rehearse` and once over a real socket.
- What follows the loop runs once for every way to end, also with random endings at the same moment. Code and reason arrive in Chrome, Firefox and WebKit.
- A copy of roost on `converse` passes its tests and `strangers.mjs`, and `talk.finch` gets shorter, or the design is wrong. In the prototype 229 lines became 118.

## Plan

1. `Outbox.close(_ why:)` and `why()`, and `converse` with the codes. This is useful alone.
2. A page in the guide: the rule for the page, and the room.
3. `whenClosed`, and `AccessLog` using it.
4. `hold`, `Wire`, and `rehearse` in `wisp_testing`, once that crate exists.
5. *Standard library:* a limit for incoming messages, and how the connection ended.

## Unresolved questions

1. **Does the closing code replace a message `refused`?** Recommended: yes. A slow page with a full outbox can still be told, and all programs share one rule for coming back.
2. **Does a page that says too much have to come back, instead of being read slowly?** Recommended: yes, because of the ghosts.
3. **Must `stillAllowed` be given?** Recommended: yes, even though a public socket then has one odd argument.
4. **Is it enough to count waiting messages, and not bytes?** Recommended: yes for now. Bytes are known only after encoding, which happens in the writer. The price: 1,000 waiting messages of 2 MiB are 2 GB.
5. **Leave out rooms, topics and presence?** Recommended: yes, until a third application needs them.

## Future possibilities

Encoding a message once for a whole room. A small script for the page that knows the codes. Sending sockets away in batches before a stop ([RFC 0014](0014-work-beside-the-server.md)).

## What was checked

- **Run, today's way, in a small program:** the refusal that never arrives, the skipped message, and the ghost of 26 s. The first two were seen in Chrome 159. Roost and folio have the same lines, but were not run for this.
- **Run, the prototype** (233 lines in a copy of `wisp`): all its tests, with seven endings in `rehearse`. In Chrome the codes 4400, 4401, 4403, 1009, 1011 and 1013 with their reasons. With bare connections: no answer to pings, no answer to the closing frame, reading nothing. 1001 after SIGTERM. The room, with three pages.
- **Run, a copy of roost** with `talk.finch` rewritten: its 30 tests that remain, and `strangers.mjs` changed to look at codes, without the scenario of the proxy. The page itself was not adapted.
- **Measured** on this Mac while it was busy, one page or 1,000 idle sockets: the 185,000 messages a second (one run), and the memory (two runs each).
- **Read:** the linked pages, mostly as extracts.
- **Not tried:** folio on `converse`, `AccessLog` with `whenClosed` (a small middleware used it), Firefox and WebKit, a proxy in between, Linux, a socket over TLS, endings at the same moment. The 4 % for `stillAllowed` is worked out and not measured.

## What was built

As proposed, and the five questions as recommended. Folio and roost both use it, and neither has a message `refused` any more. These parts differ:

| | |
| --- | --- |
| `stillAllowed` | Is asked once before the handler runs, and not beside it, so nobody is heard who may not be there. Later a fault of the server (5xx) ends nothing, since a database that is away for a moment says nothing about the caller |
| **Not reading as a way to stay** | Whoever signs out and takes no more messages is cut off after 5 s. Without that they stayed until the pings noticed, up to a minute |
| After the handler has returned | The conversation goes on listening until the page has answered. Otherwise no ping could notice a page that takes nothing |
| More than 8 MiB | Was an end without a reason. Now 1009 from the page, and 1011 with the size in the log to the page |
| `sessions.stillHolds` | Answers with a `Result<Void, Abort>`, so that it fits |
| A line in the log | `AccessLog` writes `socket closed` with the code, the reason, how many messages it heard and how long it took. An error for 1011 |
| `rehearse` | Is with the tests of `wisp` until there is a `wisp_testing` ([RFC 0005](0005-testing.md)). `hold` and `Wire` are public already |

In folio, an edit that does not fit ends with 4409, after which the page of a commenter starts over from the server's copy. Lost access is 4403 and ends it for good. Until now the page told these apart by the words "no longer". An edit that could not be saved is 1011, so the page comes back instead of stopping. A page in either application waits longer each time after 1011 and 1013.

- **Tests:** every ending in the table, in memory and over a real port, with 1001 at a stop. 300 conversations with three random endings at the same moment, in each of which the line after the loop ran once. Pages that read nothing. The room with two pages.
- **Tried:** all scenarios of both applications in Chrome, those of roost in Firefox, and one of folio's refusals in Firefox and WebKit. `strangers.mjs` with the codes: a flooding page is gone at once, and somebody who signs out and answers nothing leaves the room.
- **Not tried:** a proxy in between, Linux, a socket over TLS. The cost of `stillAllowed` was still not measured.

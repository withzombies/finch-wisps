# RFC 0019: One allowance for middleware and handlers

**Status:** Accepted on 24 December 2026 and **implemented**. *Today* means `90d5b11` (December 2026). Code marked `ignore` shows the proposal. It was compiled as a prototype beside `wisp`, see [What was checked](#what-was-checked).

## Summary

`RateLimit` is middleware and `Throttle` is called by hand. They count the same thing in two ways, and neither can do what the other does. This proposes one value, `Allowance`, that says how much a key may do in which time. A handler spends from it, and middleware does too:

```finch,ignore
let guesses = traffic.Allowance.new("guesses", 10, per: time.Duration.minutes(5))

let spent = traffic.spend([visitors.of(req), guesses.of(account)]).orAbort()?   // from all of them, or from none
spent.giveBack()                                                               // it did not count after all

door.use(traffic.RateLimit.new([visitors, calls.by(traffic.ByPrincipal.new())]))
```

A second value, `Places`, says how many may do something *at the same time*, for sockets and exports. Each server counts for itself. A store that several servers share is left out, since nobody here needs one.

## Motivation

| | `RateLimit` | `Throttle` |
| --- | --- | --- |
| Where | Only as middleware | Only by hand |
| Rule | Refills evenly | Starts afresh at the end of a window |
| Time | Has a clock | `now:` at every call |
| Key | A `RequestKey` | Text |
| Giving back | No | Only everything, with `reset` |
| Answer | `RateLimit` headers and `Retry-After` | `Retry-After` |

**Whoever is refused by one limit still pays the other.** Folio counts letters by sender and by address, one after the other ([limits.finch:88](../../../apps/folio/src/web/limits.finch#L88)). With 3 letters for Ada and 1 for Bob's address, the second and third to Bob were refused. After that Ada could not write to anybody else either.

**Whoever is refused and keeps asking is forgotten.** `RateLimit` saves a key only when it allows something ([rate_limit.finch:65](../src/traffic/rate_limit.finch#L65)). With room for 100 callers, `eve` had used up one request an hour and asked again after each new caller. Before 100 of them had come, she got another. With the usual room it takes at most 100,000.

**`reset` helps strangers.** Folio also counts guesses at a name from everybody, 100 in five minutes. When the owner signs in, that count starts afresh ([limits.finch:83](../../../apps/folio/src/web/limits.finch#L83)), and strangers have 100 new guesses.

**The headers are out of date.** We send `r` and `t`. [Version 12 of the draft](https://www.ietf.org/archive/id/draft-ietf-httpapi-ratelimit-headers-12.txt), of 20 November 2026, calls them `a` and `w`.

**Nothing holds a place for a key.** `ConcurrencyLimit` has no key and does not count open sockets ([load_limits.finch:11](../src/traffic/load_limits.finch#L11)). Roost wrote an actor for it ([hall.finch:62](../../../apps/roost/src/live/hall.finch#L62)). It takes a place, runs the call and gives the place back in the next line ([talk.finch:31](../../../apps/roost/src/live/talk.finch#L31)). If the task is cancelled, that line never runs.

**An actor is slow when many ask at once.** `Throttle` takes 0.5 µs for one task, and 3 µs when 18 ask, because each call then waits for another thread. See [the measurements](#cost).

## Guide-level explanation

### In a handler

```finch,ignore
let uploads = traffic.Allowance.new("uploads", 200, per: time.Duration.hours(1))

uploads.spend(me.id).orAbort()?
```

`uploads` may be used up at once and then refills evenly, one every 18 seconds. If it is empty, the answer is 429 with `Retry-After`. Make an allowance once, when the program starts. All copies share its counts. What counts more than once has a cost: `bytes.spend(me.id, cost: size)`.

### Several at once

This is folio's `letter`, without its count by visitor:

```finch,ignore
traffic.spend([
    letters.of(person.id),
    lettersTo.of(traffic.keyOf([kind, address.key()]))
]).orAbort()?
```

If the second refuses, the first gets back what it paid. `keyOf` joins parts so that `ab, c` and `a, bc` differ. **Put the count by address first.** Who is refused there makes no new key in the others.

### Giving back

```finch,ignore
let spent = traffic.spend([visitors.of(req), guesses.of(traffic.keyOf([visitor, account])), guessesInAll.of(account)]).orAbort()?
if !isRight { return .err(wisp.Abort.field("password", "is not the right one")) }
spent.giveBack()
```

A right password gives back its own attempt and nobody else's. This is what [RFC 0009](0009-signing-in.md) needs. If the last line is forgotten, too much is counted and never too little.

### In front of routes

```finch,ignore
let visitors = traffic.Allowance.new("visitors", 200, per: time.Duration.minutes(1)).by(traffic.ByClientAddress.new())

door.use(traffic.RateLimit.new([visitors]))
```

`by` says whose allowance a request uses. The same `visitors` works in a handler as `visitors.of(req)`, and both use the same counts. A request that cannot be told apart uses an allowance that all such requests share, as today.

- `calls.by(…).costing { req in if req.method() == .post { 5 } else { 1 } }`
- `RateLimit.new([misses]).givingBack { reply in reply.err()?.status != .some(404) }` counts only what was not found.

### At the same time

```finch,ignore
let pages = traffic.Places.new("pages", 10)

pages.hold(who.account) { greet(channel, who, code, hall) }
```

`hold` runs the closure if the key has a place left. The place is free again when the closure ends, fails or is cancelled. Otherwise the result is `.err(Full)`. A socket decides itself what to say then. In a handler, `exports.hold(me.id) { exported(doc) }.orAbort()?` makes it a 429.

## Reference-level explanation

```finch,ignore
impl Allowance {
    pub static func new(_ name: String, _ most: Int, per: time.Duration) -> Allowance
    pub func remembering(atMost: Int) -> Allowance          // 100,000 keys unless told otherwise. Also withClock(_:)
    pub func of(_ key: String, cost: Int = 1) -> Claim
    pub func spend(_ key: String, cost: Int = 1) -> Result<Spent, Refused>
    pub func by<K: RequestKey>(_ key: K) -> Rule            // rule.of(req) -> Claim
}
pub func spend(_ claims: [Claim]) -> Result<Spent, Refused>
pub func keyOf(_ parts: [String]) -> String
pub struct Refused: Equatable, Debug { pub let name: String  pub let wait: time.Duration }

// of Places
pub func hold<T>(_ key: String, _ body: () -> T) -> Result<T, Full>
```

`Refused` and `Full` are `AbortError`s. `finch lint` warns if the result of `spend` is thrown away.

### The rule

It is the one `RateLimit` has now. One number is kept for each key, the time at which its allowance will be full again. A use moves it by `per / most`, and is refused if it would be more than `per` ahead. **In any time as long as `per`, at most twice `most` get through**, as with a fixed window. The difference is that after a refusal one waits for one use and not for the end of the window.

- A refusal costs nothing. It is still saved, so that the caller is not forgotten.
- All time comes from a `datetime.Clock`, as elsewhere in `wisp`, so the `MovingClock` of [RFC 0005](0005-testing.md) moves it. If the machine's clock is set back, nobody waits longer than `per`.
- A cost above `most` is always refused, and one below 0 counts as 0. A request must not be able to stop the program with a number.

**All or none:** `spend` takes from one after another. If one refuses, it gives back to those before it. So for a moment an allowance can look emptier than it is, and somebody else is refused who need not have been. It lets nobody through who should have been refused, except in the rare case below. A single step would need one lock around all counts, or an order of locks.

**Giving back:** time gives back too. A use that was made a while ago may have been refilled already, and giving it back again would be a present. So each use remembers when the allowance was going to be full, and only what is still missing until then is returned.

In 300 random runs of 60 steps, simply adding uses back, up to the limit, let 146 too many through. This rule let 1 through, where several returns overlapped. We accept that. `giveBack` works once for each `Spent`.

### Keys that strangers choose

- A table has 32 parts, each with a lock and two halves. When the newer half is full, the older one is dropped. No use has to search the table.
- It never holds more than `atMost`. Of 100,000 different keys, 79,694 were still there, since the parts do not fill evenly.
- 100,000 keys took 7 MB, without the text of the keys. Text above 64 bytes is replaced by its SHA-256, as today.
- **Whoever can send enough new keys can push others out.** That is the price of a bound. Refusing all new keys instead would lock everybody out. Each allowance has a table of its own, so a flood of addresses does not touch the count by account.

**Addresses:** `ByClientAddress` stays as it is. It takes `req.clientIp()` and counts IPv6 by /64. A provider should give a home a /56 and a business a /48 ([RIPE-690](https://www.ripe.net/publications/docs/ripe-690/)), which are 256 and 65,536 allowances. So a limit by address alone does not stop guessing. Count by account as well.

### Headers

Only `RateLimit` sends them. A handler's refusal has `Retry-After` and no more, since the count for a name would tell strangers that somebody else is guessing. The draft [warns of this](https://www.ietf.org/archive/id/draft-ietf-httpapi-ratelimit-headers-12.txt) in section 9.2.

```text
RateLimit: "burst";a=1;w=5, "day";a=99;w=85536
RateLimit-Policy: "burst";q=2;w=10, "day";q=100;w=86400
```

- `a` is what is left, `w` the seconds for which it should last. We send the time until the allowance is full, but never so little that `a / w` is faster than the refill. The draft asks for such a cap (section 5).
- On a refusal `a` is 0, and `w` is the same as `Retry-After`. The draft says that `Retry-After` should not end before `w`. Today we send 5 and 10 there.
- No headers on 3xx, as the draft advises: a client could wait before it follows. Names must differ, also in capitals. `RateLimit.new` checks that.

### Cost

Microseconds for each use, on all tasks together: time that passed, divided by uses. Lower is better.

| | 1 task | 18 tasks | 1,000 tasks |
| --- | --- | --- | --- |
| `Throttle`, 100,000 keys | 0.5 | 2.9 | 3.0 |
| `Allowance`, 100,000 keys | 1.3 | 1.0 | 1.0 |
| Two allowances in one `spend` | 2.4 | 1.6 | 1.6 |
| `Throttle`, all with one key | 0.3 | 2.5 | 2.8 |
| `Allowance`, all with one key | 1.2 | 1.3 | 3.8 |
| A request through the kernel, no limit | 2.7 | 2.3 | 3.2 |
| … with `RateLimit` today | 8.1 | 8.9 | 8.1 |
| … with the new one | 10.5 | 5.1 | 4.7 |

Release build, Mac mini M1 with 8 cores and a load of about 2, Finch as installed on 24 December, second of two similar runs. A busy M5 Max showed the same picture.

**The counts are in mutexes and not in actors.** The table alone, with 1,000 tasks and 100,000 keys: 32 mutexes 0.4 µs, 32 actors 1.4 to 1.9. A single task pays more than today, mostly for the clock and for the `Spent`. One key for everybody stays as slow as an actor under 1,000 tasks. Compared with the 13 ms of a password, none of this matters. It matters for a limit in front of every route.

**One trap:** the new table must be built in what the closure of `withLock` returns. The first prototype did it in a helper, and every use copied the table. A benchmark with one part and 100,000 keys did not end within minutes.

### Several servers

**Each counts for itself**, so three servers allow three times as much. For most limits that is right: open sockets, exports and uploads use up *this* server. For guesses, divide the number by the servers.

No trait for a store is proposed. Roost runs on one server. Folio runs on a few, which must go on working while cut off, so a shared count could not be relied on there. A trait with one implementation is a guess. A real one needs an answer that does not exist today ("the store does not answer"), a trip over the network in each request, and a script in the store so that two servers do not both take the last one. `Refused` can get a case for that when somebody needs it.

### What goes, what stays

- `Throttle` goes, and with it `reset` and `now:`. `RateLimit` keeps its name and takes rules. `PasswordLogin.throttled` changes with RFC 0009.
- `ConcurrencyLimit` stays. It protects the server from everybody and answers 503. `Places` protects everybody from one, and answers 429.
- `Idempotency` stays, and `RecentMap` with it. It keeps replies and not numbers.
- **In the application:** all numbers, which keys to count, and lists of whom to let in or keep out. Folio's larger allowance for unknown addresses stays there too.

**In the standard library:** nothing. A program without a web server can want limits by key. But which rule and which bound are choices, and `Mutex` is enough to build it fast. `sync.TokenBucket` has no clock and no keys. When Finch gets defaults that are structs, `per:` could have one. It should not: a limit without its time is easy to misread.

## Drawbacks

- Every caller of both types has to change. A burst can be as large as the whole allowance. Whoever wants less gives two.
- `.orAbort()?` is longer than `Throttle`'s `?`. In return a socket learns how long to wait without reading a header.

## Rationale and alternatives

- **Do nothing.** The two types stay apart, and folio's 97 lines are written again by the next program.
- **Give `Throttle` a clock and leave the rest.** Smaller. Paying twice, `reset` and the two rules stay.
- **Look at all counts first and then take**, as Laravel does. Two requests can both look before either takes, and too many get through.
- **One table for all allowances.** `spend` could be a single step, but a flood of addresses would push out accounts.
- **`forget(key)`**, to let somebody in again. Left out, since `giveBack` covers every use found here and `forget` is what helps strangers today.
- **Wait instead of refusing.** Requests that wait hold a connection, and most clients give up.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Laravel** | [Several limits, and `after` to count only some answers](https://laravel.com/docs/13.x/routing#rate-limiting). By hand: [`increment`, `remaining`, `clear`](https://laravel.com/docs/13.x/rate-limiting) | The best set of features. The middleware [looks at all, then counts](https://github.com/laravel/framework/blob/13.x/src/Illuminate/Routing/Middleware/ThrottleRequests.php). The docs warn of this race only for use by hand |
| **Rails** | [`rate_limit to: 10, within: 3.minutes`](https://api.rubyonrails.org/classes/ActionController/RateLimiting/ClassMethods.html) | Each request moved the end of the window, so [people below the limit were refused](https://github.com/rails/rails/issues/55305). Two limits need names |
| **rack-attack** | [Counts in the cache](https://github.com/rack/rack-attack) | A full Redis [takes the site down](https://github.com/rack/rack-attack/issues/511), open since 2020 |
| **Django REST** | [Throttles for each view](https://www.django-rest-framework.org/api-guide/throttling/) | Its own docs say that a few too many get through at once, and that it is no protection against guessing |
| **django-ratelimit** | [Advises](https://django-ratelimit.readthedocs.io/en/stable/security.html) counting by address and by name. [IPv6 by /64](https://github.com/jsocol/django-ratelimit/blob/main/django_ratelimit/core.py) | Same as ours. A hard block can shut out the owner |
| **Bucket4j**, used with Spring | [Several limits in one bucket, and `addTokens`](https://bucket4j.com/8.14.0/toc.html) to give back | A bucket has one key. `addTokens` just adds. In our prototype that gave the 146 too many above |
| **Resilience4j** | [`Bulkhead`](https://resilience4j.readme.io/docs/bulkhead): how many at once | A type of its own, like `Places`, but without keys |
| **Ktor** | [`requestKey`, `requestWeight`](https://ktor.io/docs/server-rate-limit.html) | A cost for each request. Sends the older `X-RateLimit` headers |
| **Hammer** for Phoenix | [Five rules, two kinds of memory](https://hammer.hexdocs.pm/readme.html) | [Its changelog](https://github.com/ExHammer/hammer/blob/master/CHANGELOG.md) shows the price of many: wrong waits, costs above the limit let in, a lock left behind by a killed process. We have one rule. [PlugAttack](https://github.com/michalmuskala/plug_attack) bounds its memory only by a sweep each period |
| **Go** | [`Reservation.Cancel`](https://pkg.go.dev/golang.org/x/time/rate) | Gives back "as much as possible", because others came after. That is our rule. It has no keys, so everybody writes a map around it *(from memory)* |
| **nginx** | [`limit_req`](https://nginx.org/en/docs/http/ngx_http_limit_req_module.html) forgets the key used longest ago. [`limit_conn`](https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html) refuses everybody when full | For rates, forgetting is the better failure. Ours for `Places` cannot fill up, since only keys in use are kept |
| **Envoy** | [Sorts limits](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/local_rate_limit_filter) so that a refusal mostly costs the others nothing, and names the exception | Sorting is not enough. Give back |

## Verification

- The three programs of the motivation, turned round: Ada still has two letters, `eve` stays out through 10,000 other keys, and a stranger has no more guesses after the owner's sign-in.
- 64 tasks spend from two allowances of 100 and 50: exactly 50 succeed, and the first has exactly 50 left.
- Random uses and returns, compared with a run in which the returned ones never happened. `hold` that ends, answers with an error and is cancelled, more often than there are places.
- Every header above, against the draft. A new version of it fails no test, so the doc comment names the version.

## Plan

1. `Allowance`, `spend`, `giveBack` and `keyOf`. `RateLimit` on top of them, with the new headers. This repairs forgetting and the headers.
2. Remove `Throttle`. `PasswordLogin` takes an `Allowance` until RFC 0009 changes it.
3. `Places`.

## Unresolved questions

1. **Is each server counting for itself enough, without a trait?** Recommended: yes. [The comparison](../../../docs/comparison/web.md) wanted a trait. Looking closer, nobody here would use it.
2. **Send the draft's headers although they still change?** Recommended: yes, since we do already. Clients must ignore what they do not know.
3. **Should everybody without a known address share one allowance of the usual size?** Recommended: yes, as today. If that hurts, the proxy is set up wrongly.
4. **Should `ByClientAddress` take a length, such as `new(v6: 48)`**, for a second, larger count by network? Recommended: yes, in step 1. /64 stays the default.
5. **May `ConcurrencyLimit` stay beside `Places`?** Recommended: yes. They answer different questions with different codes.

## What was checked

- **Run, today's code:** paying twice, and forgetting. The program for `eve` had room for 100 keys, not 100,000.
- **Run, with a prototype of 330 lines beside `wisp`:** 13 tests with all points under Verification except the owner's sign-in seen from a stranger, which follows from `giveBack`. Also costs, 404s only, IPv6, and the examples above, some with simpler names. The tables, on both machines.
- **Read:** folio's `reset` and roost's places. Neither was run. The draft (versions 10 to 12), Laravel's, Rails', Go's and django-ratelimit's source, both issues and Hammer's changelog directly. The other pages through a tool that sums them up. Laravel's page on routing is cited from the comparison.
- **Not tried:** `new(v6:)`, a real WebSocket in `hold`, x64 or Linux, several servers, and the change in `PasswordLogin`.

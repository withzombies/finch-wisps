# RFC 0004: A cache

**Status:** Accepted on 24 December 2026. Finch has it now as `sync.Cache`, so `wisp` has nothing to build. *Today* describes `wisp` at `4ab1e50` and Finch at `e6ea4945` (December 2026). Examples marked `ignore` show the proposed syntax.

## Summary

There is no way to keep an answer for five minutes that is right and short. `sync.ConcurrentMap` never forgets, and lets a hundred callers do the same work. This proposes **`sync.Cache` in the standard library**: bounded, with an end for each value, and one load for each key however many ask.

```finch,ignore
let weather: sync.Cache<String, Weather, WeatherError> = sync.makeCache(atMost: 10_000, lasting: time.Duration.minutes(5))

let today = weather.get(city) { fetchWeather(city) }?
```

`wisp` needs nothing for this. A cache that several servers share is left out on purpose.

## Motivation

**The obvious code does the work a hundred times.** Look in the map, and if nothing is there, load and store. With 100 callers at the same moment, the value was loaded 100 times. This happens whenever a much-used value ends, which is when the server is busiest.

**The function that looks right holds up others.** `ConcurrentMap.getOrInsert` loads once. But it locks a part of the map while it loads, so other keys in that part wait too. 20 keys that take 20 ms each took 63 ms together instead of 20, and reading a value that is there can wait for a slow server.

**Nothing forgets.** If a visitor can choose the key, memory fills up.

**It is written again and again.** `wisp` has a private `RecentMap`, a map that forgets, in three places (`RateLimit`, `Throttle`, `Idempotency`). `Idempotency` also has its own rule for "somebody is already working on this". `folio` has `Historians`, which keeps the last eight.

## Guide-level explanation

```finch,ignore
let birds: sync.Cache<Int, Bird, SqlError> = sync.makeCache(atMost: 1_000, lasting: time.Duration.minutes(1))

func bird(_ id: Int) -> Result<Bird, SqlError> { birds.get(id) { load(id) } }

func rename(_ id: Int, _ name: String) -> Result<Void, SqlError> {
    save(id, name)?
    birds.forget(id)
    return .ok(())
}
```

- The first caller loads. Whoever asks meanwhile waits and gets the same answer.
- **An error is not kept**, but those who are already waiting get it too. So a service that is down is asked once, and not by a hundred callers one after another.
- Call `forget` after the change was saved, not before.

**Put into the key whatever the answer depends on.** If people see different things, the person belongs in the key. Otherwise one sees what was meant for another. The key can be any `Hashable` struct, so there is no need to glue strings together:

```finch,ignore
struct Seen: Hashable, Equatable { let person: Int  let document: String }
```

**When not to use it.** A row by its key takes 0.05 to 0.2 ms, so a cache gains little and can be out of date. Use one for what takes milliseconds: another service, a sum over many rows, a picture made smaller.

**Several servers** each have a cache of their own. `forget` reaches only one of them, and the others go on with the old value until its time is over. Choose a time that you can live with.

### Better old than slow

```finch,ignore
sync.makeCache(atMost: 1_000, lasting: time.Duration.minutes(5), staleFor: time.Duration.minutes(1))
```

In the minute after its end, the first caller loads the value anew, and everybody else gets the old one at once. If loading fails, the first caller gets the error.

## Reference-level explanation

```finch,ignore
pub class Cache<K: Hashable & Send, V: Send, E: Send> { … }

pub func makeCache<K: Hashable & Send, V: Send, E: Send>(
    atMost: Int, lasting: time.Duration, staleFor: time.Duration = …
) -> Cache<K, V, E>

impl<K: Hashable & Send, V: Send, E: Send> Cache<K, V, E> {
    pub func get(_ key: K, _ load: () -> Result<V, E>) -> Result<V, E>
    pub func peek(_ key: K) -> V?
    pub func forget(_ key: K)
    pub func forgetAll()
    pub func count() -> Int
}
```

1. **No lock is held while loading.** Each key that is being loaded has a flight, and those who wait for it wait there.
2. **Cancellation.** If the caller who loads is cancelled, the next one who waits loads instead. Nobody gets an error because somebody else gave up.
3. **`forget` during a load.** Whoever waits already gets that value, but it is not kept, and whoever asks later loads anew. Otherwise a value from before a change could stay for its whole time.
4. **Bound.** At most `atMost` values. It keeps two halves, as `RecentMap` does: when the newer one is full, it becomes the older one, and the older one is dropped. A value found in the older half moves to the newer. No operation goes through all values. Flights are not counted, since there are never more of them than callers.
5. **Time** is measured with a clock that never goes back. It runs from the end of loading.
6. **Loading the same key inside its own `load`** would wait forever, and is a programmer's mistake. The guide has to say so.
7. **`E` is part of the type**, because those who wait get the same error.

### Speed

From a prototype, on an Apple M5 Max, one run. Nanoseconds for a value that is there, with 900 keys:

| Tasks at once | One lock | 64 parts | `ConcurrentMap.get` |
| ---: | ---: | ---: | ---: |
| 1 | 280 | 400 | 140 |
| 2 | 7,310 | 1,350 | 1,180 |
| 4 | 11,100 | 3,830 | 2,960 |
| 8 | 19,530 | 7,550 | 7,780 |

Three things follow:

- **It has to be in parts**, as `ConcurrentMap` is.
- Parts do not make it scale. With 8 tasks, a hit costs about 8 µs. That is as much as `ConcurrentMap` itself needs, so it is not the fault of the cache. I did not look for the cause. [Passing shared objects without waiting for other cores](../../../../finch-lang/docs/rfcs/open/shared-object-calls.md) is about costs of this kind.
- 8 µs is still little beside anything worth keeping.

## Why in the standard library

- **It has nothing to do with the web.** A compiler, a crawler or a game wants the same.
- **It has one right behaviour.** What happens on cancellation, errors and `forget` is correctness, not taste. All three are easy to get wrong, and the short version that everybody writes gets all of them wrong.
- **It needs what is private in `sync`.** The parts of `ConcurrentMap` cannot be used from outside. If the runtime gets a cheaper lock for reading, a cache there gets it too.
- **`getOrInsert` already invites this use** and does not suit it. Its documentation should point here.

What speaks against it: something in the standard library cannot be changed easily. Go keeps the part that shares a load [outside its standard library](https://pkg.go.dev/golang.org/x/sync/singleflight), but has a copy inside for its own use. So the proposal is small, and leaves out weights, listeners and statistics.

If Finch says no, the same code becomes a crate here that depends on nothing. Only the speed might suffer.

## Drawbacks

- `makeCache` needs its types written out, because `E` cannot be guessed.
- People will use it for rows that change, and wonder about old values.
- `RecentMap` cannot go away in all three places. `Idempotency` bounds bytes and not a number of values.

## Rationale and alternatives

- **Do nothing.** Then everybody writes the first example of *Motivation*.
- **Only share the loads**, as Go's `singleflight` does. Less to decide, but time and bound are then again everybody's own, and `forget` during a load needs both parts to work together.
- **A cache in the database or in Redis**, shared by all servers. It loads once for all, and survives a restart. But every value has to be encoded, each hit is a round trip, and with a database it costs as much as the query that it saves. Later, if somebody needs it.
- **Load anew in the background** before a value ends. In Finch no task outlives its scope, so the cache would need a task of its own and somebody to run it. `staleFor` gives nearly the same without one.
- **Keep errors for a short time too.** It protects a service that is down. But a mistake of a moment then lasts. Whoever wants it can make the `Result` the value.
- **Keep whole pages**, as a middleware. `CacheControl` and `ETag` do that with the browser and the proxy, and cannot give a private page to somebody else.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Laravel** | [`Cache::remember`](https://laravel.com/docs/12.x/cache). When several miss at once, each does the work, unless you take a lock. `flexible` gives the old value while a new one is made | The short form has to be the safe one |
| **Rails** | [`race_condition_ttl`](https://guides.rubyonrails.org/caching_with_rails.html#low-level-caching-using-rails-cache) keeps an old value a little longer while one process makes the new one. It does not help the first time | `staleFor`, together with shared loads, which help the first time as well. Rails keeps its cache [in a database](https://guides.rubyonrails.org/caching_with_rails.html#default-store-solid-cache) by default, for much larger values than ours |
| **Go** | [`singleflight.Do` and `Forget`](https://pkg.go.dev/golang.org/x/sync/singleflight) | The same rule for `forget`. There a cancelled caller cancels the work for everyone who waits *(from memory)* |
| **Caffeine** (Java) | [Old values while a new one loads, and an end after which callers wait](https://github.com/ben-manes/caffeine/wiki/Refresh) | Two times, as with `lasting` and `staleFor`. It has far more settings than we need |
| **Memcache at Facebook** | Leases stop an old value from being stored after a change *(from memory, I could not open the paper)* | Rule 3 |

## Verification

- 100 callers of one key load once. With an error they all get it, after one load.
- One slow key does not delay another key, in the same part as well.
- `forget` during a load, and a cancelled loader, as in rules 2 and 3. Leaving out either rule must make its test fail.
- Random keys never pass the bound.
- Random operations on several tasks, compared with a simple model: no value is older than the last `forget` before the question.

## Plan

1. Send this to Finch as an RFC, with the prototype.
2. *Standard library:* `Cache` without `staleFor`, and a hint in the documentation of `getOrInsert`.
3. `staleFor`.
4. In `wisp`, see whether `RateLimit` and `Throttle` get simpler with it. If they do not, leave them.

## Unresolved questions

1. **Standard library or a crate here?** Recommended: standard library.
2. **Is a bound required?** Recommended: yes, as with the queries of `wisp_orm`. A number has to be thought about once.
3. **A cache for several servers?** Recommended: not now.

## What was checked

- **Run:** 100 loads and 63 ms with `ConcurrentMap`. The prototype: 20 loads for 100 callers of 20 keys in 22 ms, one load for 100 callers when it fails, a value forgotten during its load, a cancelled loader, and the bound after 100,000 keys (it held 5,022 of at most 10,000). The table of speeds.
- **Not built:** `staleFor`, `forgetAll`, moving a value to the newer half, and a clock that never goes back. The prototype used the time of day.
- **Read:** `sync/concurrent.finch` and the linked pages, some only as search results.

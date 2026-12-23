# Roost: calls for a whole team

**Status:** Plan, December 2026. Only the experiment in `spike/` is built. *Roost* is a working name: where birds gather.

Roost is a second large example next to `folio`: video calls in the browser, like Google Meet. `folio` is about storing and merging. Roost is about time: thousands of small packets a second, each worthless if it is late.

**The goal is 50 people in one call**, each seeing up to nine others and hearing the three who speak. Everyone sends their camera once, to the server, and the server passes on what each person needs.

It should also show that `wisp` suits an application that is not about documents. It uses `wisp_orm`, `wisp_sessions` and `wisp_queue`, which `folio` does not.

## What we know already

Browsers demand encryption (DTLS and SRTP) that Finch's library does not have. We use the Rust library [`str0m`](https://github.com/algesten/str0m), whose main purpose is a server like this one. It opens no sockets and starts no threads. It is given packets and says what to send, so everything else stays in Finch.

The experiment is a Finch server with a Rust wrapper of about 100 lines. One page sends its camera, others watch. Run on an Apple M5 Max, everything on one machine:

| Question | Answer |
| --- | --- |
| Does `str0m` work through Finch? | Yes, unchanged, with headless Chrome and its fake camera |
| Picture and sound to 8 pages at once | No packet lost, about 20 pictures a second, as many as the fake camera makes |
| One camera in three sizes, and the server picks | Yes: 320, 640 and 1280 pixels wide |
| Finch's UDP, packets of 1,100 bytes | 200,000 a second on one socket, 330,000 on eight |

Forwarding one stream of 1 Mbit/s to many, with a load generator instead of browsers:

| Streams out | Processor cores | Memory | Delay, half / 99% / worst |
| ---: | ---: | ---: | ---: |
| 100 | 0.17 | 136 MB | 4 / 7 / 9 ms |
| 300 | 0.43 | 353 MB | 8 / 16 / 24 ms |
| 600 | 0.89 | 674 MB | 18 / 40 / 59 ms |

Every picture arrived. 50 people who each watch nine need 450 streams, most of them smaller than these. So the processor is not the limit. **At roughly 2 Mbit/s for each person (an estimate), the network is:** about 100 Mbit/s out for one full call.

The delay includes the load generator, which ran on the same machine. The 600 pictures are also sent in one burst, because all of them have the same source.

**Not tested:**

- changing who is shown in a running stream
- packet loss and slow connections
- many people sending at once
- Firefox, Safari and phones
- a real network
- Linux

The first three decide whether large calls work, so step 1 is about them.

## How it works

```text
 browser ──── HTTPS and WebSocket: who is here, chat, hands ────  wisp
    │                                                              │
    └──────── UDP, encrypted: sound and pictures ── connection ── Room
```

- **A connection is one task**, which alone owns its `str0m` object. The library demands that every change is followed by asking for everything it wants to send. One owner makes that easy to keep, and the compiler refuses to share the object.
- **A `Room` is an actor.** It knows who is there, who speaks and who watches whom. It decides, and never touches a packet.
- **Sound and pictures stay in Rust.** Finch passes on a small handle, however many people get the picture. Nothing is copied into Finch.
- **One UDP port for everybody**, which is easier to open in a firewall. A new connection is recognised by the name in its first packet, and later by its address. The experiment uses a port for each connection.

### Places instead of people

Each page asks once for nine places for pictures and three for sound. The room then decides who fills each place. When someone comes, leaves or speaks, nothing is negotiated anew, which would be slow and is where such programs tend to break. The server renumbers the packets, so that the browser sees one unbroken stream. Someone new can only appear with a whole picture, so the server asks that person's browser for one.

### Which size for whom

Each browser sends three sizes. A viewer gets the largest that fits the place on their screen and their connection. When the connection gets worse, pictures shrink first, then the least important disappear. **Sound is never given up.** `str0m` estimates the speed, and the rule for dividing it is ours: a plain function that is tested without a network.

### Who is speaking

Browsers send the loudness with each packet of sound, so the server does not have to decode it. Three voices are passed on. A short cough must not take over the screen, so somebody has to speak for a moment before they are shown large.

## Parts

| Part | Holds |
| --- | --- |
| `crates/wisp_rtc` | A connection to a browser, for any Finch program. The Rust wrapper is inside, and its public API names no type of `str0m`. Knows nothing of rooms |
| `apps/roost/src/model` | Roles, places, sizes and who speaks. Plain functions |
| `apps/roost/src/storage` | Accounts, rooms and invitations, with `wisp_orm` |
| `apps/roost/src/live` | `Room`, connections, the socket |
| `apps/roost/src/web` | The HTTP API, with forms read by `wisp_input` |
| `apps/roost/client` | Elm, and JavaScript for camera and connection |

**The page is written in Elm.** Elm decides what is shown: people, places, buttons, chat, devices. A small JavaScript part owns what Elm cannot hold: the camera, the connection and the `<video>` elements. They talk through ports, and a custom element `<roost-video place="3">` puts a picture where Elm wants it. `folio` divides its editor in the same way.

## What a call can do

**First version:** accounts, a room with a link, a lobby where the host lets people in, choosing camera and microphone before joining, mute, showing your screen, a grid and a large speaker, chat, raising a hand, and removing somebody.

**Later:** recording, reactions, captions, several servers, joining without an account.

**Not planned:** telephones, blurred backgrounds, mixing on the server.

## Safety

- **The server can see and hear every call.** It has to decrypt what it passes on. The page says so. Encryption from one person to the other is possible later, and then the server can record nothing.
- Joining needs a ticket, given over HTTPS to somebody whom the room admits. It ends quickly and works once. Media from an address without a valid connection is dropped before `str0m` sees it.
- Muted by the host means that the room stops passing it on, not that a page is asked to be quiet.
- Everything a page sends has a limit: pictures and sound per second, chat, and requests for a whole picture. Otherwise one page could make everybody else send large pictures all the time.
- `str0m` reads data from strangers. It is Rust, but its list of changes has several crashes from malformed packets, so we follow its versions. A crash in it would end the whole server. **How Finch reacts to a panic in Rust has to be tried in step 1.**

## Steps

Each ends with something that works and is measured.

| Step | Work | Go on if |
| --- | --- | --- |
| 1 | **The hard part, still without an app.** Changing who fills a place, ten senders at once, loss and a slow connection, one UDP port, a panic in Rust | A change shows within half a second and nothing freezes. With 5% loss sound stays clear. A slow viewer does not disturb the others |
| 2 | `wisp_rtc`: a proper API, tests with two connections and no browser, a README | All of step 1 runs on it |
| 3 | A room in the browser: Elm, camera, mute, grid, leaving and coming back | Four real tabs in a test, also in Firefox |
| 4 | Many people: places, sizes, who speaks | 50 people from the load generator, each with nine places, on one server |
| 5 | Accounts, links, lobby, host, chat, hands, screen | The first version above |
| 6 | Trying to break it: hostile packets, servers that stop, a day of calls | Memory stays level, nobody else notices |

After step 1 we know whether large calls work. If they do not, little is lost.

## What the experiment taught

- **Waiting with a time limit is easy to get wrong.** My first version put `Outbox.next()` under `tasks.withTimeout`. When the time ran out just as packets had been taken, they were gone: 6 pictures arrived in 6 seconds. The second version could release a semaphore twice, which stops the program. `spike/call/src/inbox.finch` is right, with a test that fails for the second mistake. `wisp.Outbox` should get `next(within:)`, so nobody writes this again.
- **`str0m` does not say that it may be shared between tasks**, only moved. In Finch the task that uses it has to create it. That suits this design.
- **The first build takes longer.** The encryption library contains C code and needs `cmake` or a C compiler. A complete first release build took 35 seconds.

## Risks

| Risk | What we do |
| --- | --- |
| Changing places does not work smoothly with whole pictures | `str0m` can also hand out single packets. More work for us, less delay |
| Some networks block UDP | They need a relay such as `coturn`, which we do not write |
| Cameras work only on `localhost` or with HTTPS | Trying it with a second device needs a certificate. Say how in the README |
| `str0m` breaks its API often | Its version is fixed, and only the wrapper knows it |
| Fake cameras are not people | Before step 5 is done, real people have to use it |

## Open questions

1. **The name.** *Roost*, until there is a better one.
2. **50 people?** The measurements allow more, but every number above that would have to be tested again. *Recommended: 50.*
3. **Accounts of its own, or those of `folio`?** *Recommended: its own.* `folio` keeps accounts in a form made for several servers.
4. **Must every build of the workspace build the Rust part?** *Recommended: no, until step 2 is done.*

## Try the experiment

```sh
cd apps/roost/spike/call
finch build --release
node try.mjs 8 12              # one camera, 8 pages that watch, 12 seconds. Needs Chrome
node try.mjs 1 9 h             # the camera in three sizes, and the middle one is passed on
(cd rtc && cargo build --release --bin load) && ./load.sh 100 300 600
(cd ../udp && finch run --release)
```

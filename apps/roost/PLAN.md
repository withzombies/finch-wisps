# Roost: calls for a whole team

**Status:** December 2026. Steps 1 to 5 are done: `crates/wisp_rtc`, and calls in the browser with accounts, a lobby and a host. *Roost* is a working name: where birds gather.

Roost is a second large example next to `folio`: video calls in the browser, like Google Meet. `folio` is about storing and merging. Roost is about time: thousands of small packets a second, each worthless if it is late.

**The goal is 50 people in one call**, each seeing up to nine others and hearing the three who speak. Everyone sends their camera once, to the server, and the server passes on what each person needs.

It should also show that `wisp` suits an application that is not about documents. It uses `wisp_orm` and `wisp_sessions`, which `folio` does not.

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

### With everybody sending

Step 1 measured the real thing: everybody sends three sizes and sound, and gets nine pictures and three voices.

| Question | Answer |
| --- | --- |
| 50 people, everything on the laptop | 0.7 to 0.8 cores, about 300 MB, 170 to 190 Mbit/s out and about 150 in. Pictures 3 ms late (99%: 30 to 70 ms) |
| How soon is somebody who begins to speak seen large? | 380 to 460 ms in four Chrome tabs, never frozen. 300 ms of that are the pause against coughs |
| Laptop to a second Mac, both on Wi-Fi | 380 ms, no switch missed |
| Linux, 20 ms delay each way | 550 to 630 ms. **The goal of half a second is missed here** |
| 5% loss both ways | All pictures, sound at most 60 ms late, nobody else notices |
| A line of 1 Mbit/s | Fewer pictures, full sound |
| A line of 500 kbit/s | One small picture, full sound |
| A line of 250 kbit/s | No picture, full sound, half of it 53 ms late and 99% under 220 ms |
| 50 people in a room of the finished app | 0.7 to 1 core, 290 MB, no switch missed |
| 120,000 broken packets a second and 1,500 false offers | The call is undisturbed |
| A panic in the Rust part | Ends that one connection |

The delays on Linux were measured on a busy machine, so they say more about behaviour than about speed.

**Still open:**

- One of five runs with 50 people had pictures up to two seconds late. It did not come back, and we do not know why.
- Whether lips and voice stay together.
- Safari and phones. Firefox does everything that Chrome does.
- A Linux server gives a UDP socket only 208 KB for packets that wait, and Finch cannot ask for more yet.

## How it works

```text
 browser ──── HTTPS and WebSocket: who is here, chat, hands ────  wisp
    │                                                              │
    └──────── UDP, encrypted: sound and pictures ── connection ── Room
```

- **A connection is one task**, which alone owns its `str0m` object. The library demands that every change is followed by asking for everything it wants to send. One owner makes that easy to keep, and the compiler refuses to share the object.
- **A `Room` is an actor.** It knows who is there, who speaks and who watches whom. It decides, and never touches a packet.
- **Sound and pictures stay in Rust.** Finch passes on a small handle, however many people get the picture. Nothing is copied into Finch.
- **One UDP port for everybody**, which is easier to open in a firewall. A new connection is recognised by the name in its first packet, and later by its address.

### Places instead of people

Each page asks once for nine places for pictures and three for sound. The room then decides who fills each place. When someone comes, leaves or speaks, nothing is negotiated anew, which would be slow and is where such programs tend to break. The server gives the pictures new times, so that the browser sees one unbroken stream. Someone new can only appear with a whole picture, so the server asks that person's browser for one.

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
- Only somebody whom the room has let in gets an answer to their offer, over the socket of their session. Media from an address without a valid connection is dropped before `str0m` sees it.
- Muted by the host means that the room stops passing it on, not that a page is asked to be quiet. This also holds after a broken connection. The person may turn the microphone on again, as in other programs. Whoever disturbs on purpose has to be removed.
- Whoever signs out, or whose session ends, is out of the call within five seconds.
- Everything a page sends has a limit: pictures and sound per second (`allowance.finch`, twice what is agreed or more), chat, and requests for a whole picture. Otherwise one page could make everybody else send large pictures all the time.
- Pictures only go to an address that has answered the server. With "ICE lite", which servers like this one often use, anybody in a call could send a check in the name of a victim, and the pictures went there. The addresses in an offer are ignored for the same reason: the server only answers whoever finds it.
- What the program orders, such as to hang up, is never dropped. Somebody who filled the box of their own connection could stay after being removed.
- `str0m` reads data from strangers. It is Rust, but its list of changes has several crashes from malformed packets, so we follow its versions. A crash in it would end the whole server. The wrapper therefore catches a panic and ends only that connection.

## Steps

Each ends with something that works and is measured.

| Step | Work | Go on if |
| --- | --- | --- |
| 1, done | **The hard part, still without an app.** Changing who fills a place, ten senders at once, loss and a slow connection, one UDP port, a panic in Rust | A change shows within half a second and nothing freezes. With 5% loss sound stays clear. A slow viewer does not disturb the others |
| 2, done | `wisp_rtc`: a proper API, tests with two connections and no browser, a README | All of step 1 runs on it |
| 3, done | A room in the browser: Elm, camera, mute, grid, leaving and coming back | Four real tabs in a test, also in Firefox |
| 4, done | Many people: places, sizes, who speaks | 50 people from the load generator, each with nine places, on one server |
| 5, done but for real people | Accounts, links, lobby, host, chat, hands, screen | The first version above |
| 6, done but for a day of calls | Trying to break it: hostile packets, servers that stop, a day of calls | Memory stays level, nobody else notices |

## What the experiment taught

- **Waiting with a time limit is easy to get wrong.** My first version put `Outbox.next()` under `tasks.withTimeout`. When the time ran out just as packets had been taken, they were gone: 6 pictures arrived in 6 seconds. The second version could release a semaphore twice, which stops the program. `spike/call/src/inbox.finch` is right, with a test that fails for the second mistake. `sockets.Outbox` should get `next(within:)`, so nobody writes this again.
- **`str0m` does not say that it may be shared between tasks**, only moved. In Finch the task that uses it has to create it. That suits this design.
- **A quiet stream teaches nothing about the line.** `str0m` guesses the speed from what is sent, so without pictures the guess only sinks. One small picture is therefore kept as long as possible, and filling is sent when there could be more. On a very bad line that filling takes from the voices, so without any picture it is sent for only 5 of every 20 seconds.
- **Count places late.** The library reports a connection as ready before it has listed its places.
- **The first build takes longer.** The encryption library contains C code and needs `cmake` or a C compiler. A complete first release build took 35 seconds.

- **Firefox hides `127.0.0.1` from a page that may not use the camera.** Such a visitor cannot reach a server that listens only there. A real server is not affected, and the test uses the machine's own address.
- **Whoever floods a room has to come again** (closing code 1013). Forty messages at once and ten a second are more than anybody presses. Reading such a page more slowly left it in the room for half a minute after it had closed.

- **What was asked for can arrive after nobody wants it any more.** A browser may ask for the camera for many seconds. Somebody who had gone back meanwhile found it on, on the home page. `call.js` counts how often it has let go of the devices, and drops what belongs to an earlier count.
- **Somebody whose connection breaks has to come back under the same number.** Otherwise a host who is about to remove or mute them presses on somebody who is no longer there.
- **Take the room first, then ask the database who may enter.** The other way round, a decision of the host can fall into the gap between the two.

- **Memory stays level.** Ten calls of 20 people, one after the other: 134, 146, 152, 152, 153, 155, 155, 156 MB, then 185 and 186 after a call in which the machine stalled. The number of objects does not grow from call to call. With Finch `35024243` it was 139, 143, 146 and 147 MB after four such calls.

- **After a change of network the server can go on sending to the old address** for 20 seconds, and the browser finds nothing wrong with that. The page therefore begins the connection anew when nothing has come for four seconds (`watch` in `call.js`). While it sends something itself, the server reports on that every second, so silence means trouble.
- **The server speaks no HTTPS itself.** Behind a proxy, `--public-address https://…` keeps the cookie to HTTPS and `--trusted-proxies` says whose word about a visitor's address counts. Without the second, everybody shares one allowance of 200 sign-ins a minute.
- **One thread must not carry all connections.** Finch keeps a task on the thread where it began. One thread was 70% busy in a call with 50 people, with the others idle, so the connections are dealt out among all processors (`admitAll` in `calls.finch`). Since 2026-12-24 Finch itself starts a task where there are few. Without `admitAll`, the busiest thread of a Mac mini was then at 40 to 67% instead of 27 to 30%, and the whole server took 1.1 cores instead of 1.5, with equally smooth calls. But with the server on the four slow cores only, two threads were full and half of the pictures came 270 to 510 ms late, instead of 14 to 127 ms, in three runs each. So `admitAll` stays. A later rule of Finch (`35024243`) counts busy tasks more than waiting ones. Without `admitAll` it is as good at normal speed, but on the slow cores half of the pictures were still 54 to 643 ms late in eight calls, with a median of 95, against 13 to 114 with it.
- **The call that broke down for good was Finch's fault**, in `Mutex` and in sending UDP, and is fixed in the toolchain of 2026-12-24. On a Linux machine with 10 processors, two of five calls with 50 people broke down before and two more were late. Afterwards 13 of 13 were smooth.
- **Taking many waiting packets at once changed nothing** (`receive(upTo: 64)`), neither the load, nor the delay, nor what was lost while everybody joined.
- **The large picture may take 2.5 Mbit/s.** With 1.5, Chrome used all of it and had to compress harder (QP 33 instead of 29 in a moving test picture with noise).
- **Only places with somebody in them count.** A page has nine, and room was kept for all of them. So a call of two needed 3.6 Mbit/s for 720 lines at 1.5, and got 360 lines below that. Now it needs 3.3 at 2.5, and the middle size below.
- **A small call is sharp** (`model/sharpness.finch`). With two to four people the three sizes are 360, 720 and 1080 lines at 0.5, 2.5 and 4.5 Mbit/s. That begins once every line has shown that it can carry the middle one (`Host.fits`), and ends when one cannot or a fifth person comes. A camera then needs up to 7.5 Mbit/s up; the browser leaves out the largest size if that is too much. On a Mac mini, 1080 lines were there after 6 seconds, without a freeze.
- **A weak moment is not held against a line for ever** (`waitAfter`). After one, the whole call waits before it tries the better sizes again: 15 seconds, then 30, 45 and at most 60, and 15 again once they stayed for a minute. Before, each wait was longer than the last without an end. After twelve weak moments, on a line between 2 and 8 Mbit/s, the better sizes then stayed away for two minutes or until the end of the run. With the limit they came back after one, without more freezes.
- **An estimate that stands still is begun again** (`look_again` in the wrapper). In its state for lossy lines, `str0m` 0.26 takes the best speed it measured for all that the line can carry, and it can get into that state without any loss. It then measures nothing more until that is a minute old. So on a line of 100 Mbit/s the estimate often stood at 4 to 6, and 1080 lines never came. Now they came after 6 seconds and stayed, for 77 of 90 seconds. A change that would remove this ceiling was proposed to the library (its #1204) and closed, so look again when the version changes. For such measurements let one call at a time run on a machine: with two, the browsers ran out of processor and sent smaller pictures.
- **Packets are lost only when many join at the same instant.** On Linux, with 50 people who all joined within a tenth of a second, the system dropped 3,340 and 5,076 packets with its usual buffer of 212,992 bytes. With the 4 MiB that sockets ask for now, it dropped none in three runs, and 1,249 and 2,100 in two others. During the calls none were lost. Many Linux systems allow only the small size until `net.core.rmem_max` is raised. The server logs dropped packets, except on macOS, which does not count them for each socket.
- **In Safari only one page has the camera and microphone**: the one that asked last, even if they use different cameras. The one before sends black and silence, also after the other has ended, until it asks again. The page says so and offers that (`held` and `take` in `call.js`). So two Safari windows on one computer cannot both be seen. Measured with Playwright's WebKit 27.2, which also sends and shows 1080 lines, not with Safari itself.
- **A page sends only the sizes that somebody watches**, and always the small one (`Host.watched`). Whoever is alone uploads 0.15 Mbit/s instead of 3, and somebody in a call of three whom nobody sees large 0.5 instead of 7.5. A size goes on for ten seconds after its last viewer, so that people who take turns do not start it anew each time. LiveKit does the same with five seconds. If the large one does not come within two seconds, the middle one is asked for as well.
- **The bitrates can stand on the pictures** (the button "Bitrates"): what comes for each place, and on one's own picture each size that is sent. The page takes them from the browser (`counts` in `call.js`), so they are what arrived and not what the server meant to send.
- **The large video can stay in a small window** (picture-in-picture), where the browser offers it. WebKit allowed it for the video of a call only in March 2024 (bug 268732), and still not in an app on the Home Screen (bug 303885), where only `webkitSupportsPresentationMode` says so. That one says no to every video without a picture, so each is asked once it has begun. On an iPhone (Safari 27.3.1) the window stays black and the video is paused as long as the page holds the camera, also one that is turned off. The microphone, the layout and separate sound do no harm. So `call.rest()` lets go of the camera while the window is open, and `call.wake()` takes it back. What is left is a fault of that Safari: with the microphone on, it often pauses and plays every video about 100 times a second, already in the lobby, so the button in the small window flickers. The page does not ask for it, it was not there in every call, and it stops without the microphone. No remedy is known. Jitsi Meet also goes on playing after each pause, and its small window in browsers is an experiment that one has to turn on. An iPhone stops the page's own sound and camera while another app is used, and they come back with the page.
- **Filling stands in for a picture that has not begun** (`TO_ARRIVE`). Without it the line of a viewer ran almost empty, its estimate sank, and the whole call went back to the usual sizes for 15 seconds. Two other remedies did not help: trying the line with twice the rate made it worse, and asking for less room to spare, as mediasoup does, changed nothing that could be told from chance.
- **A shared screen is sent at 2560x1440 at most.** While a 4K screen scrolls, Chrome sends several times the rate it was told. At 1440 lines, a scrolling page of text kept 15 pictures a second at 4.5 Mbit/s in a call of two.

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

## Try it

```sh
apps/roost/client/build.sh
finch run -p roost                       # http://127.0.0.1:8080/
finch build -p roost && node apps/roost/client/tests/browser.mjs   # real Chrome tabs, or BROWSER=firefox
finch build --release -p roost && node apps/roost/client/tests/strangers.mjs   # people who mean harm
node apps/roost/client/tests/many.mjs    # 50 people. Needs `load`, see below
(cd crates/wisp_rtc/rust && cargo test)   # a panic there ends one connection only
```

The measurements are in `spike/call`, after `finch build --release` there:

```sh
node speaking.mjs 4 6          # four pages, six turns to speak: how soon each is seen
node trouble.mjs               # hostile strangers
(cd rtc && cargo build --release --bin load) && ./load.sh 10 50
./lines.sh 'delay 20ms rate 500kbit' 'delay 20ms'   # Linux: ten people, one bad line
```

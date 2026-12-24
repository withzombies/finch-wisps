# wisp_rtc

Sound and pictures between browsers, through your program. Each browser sends its microphone and camera once. Your program says whom each one sees and hears, and can change that at any moment.

```finch,ignore
actor Room {
    var lines: [Int: wisp_rtc.Line] = [:]
}

impl wisp_rtc.Host for Room {
    // Everybody sees and hears everybody else.
    func ready(_ line: wisp_rtc.Line, places: Int) {
        self.lines[line.id] = line
        self.tell()
    }
    func left(_ line: wisp_rtc.Line, _ ending: wisp_rtc.Ending) {
        self.lines = self.lines.removing(line.id)
        self.tell()
    }
    func shows(_ line: wisp_rtc.Line, place: Int, _ other: wisp_rtc.Line?) {}
    func speaking(_ line: wisp_rtc.Line) {}
    func quiet(_ line: wisp_rtc.Line) {}
    func fits(_ line: wisp_rtc.Line, _ isEnough: Bool) {}
    func watched(_ line: wisp_rtc.Line, _ sizes: [String]) {}
}

impl Room {
    func tell() {
        for (id, line) in self.lines {
            let others = self.lines.values().filter { each in each.id != id }.map { each in Optional.some(each) }
            line.show(others, hearing: others)
        }
    }
}

let calls = wisp_rtc.Calls.open("192.168.1.10:7000", for: room)?
scope.spawn { calls.run() }
let answer = calls.join(offer)?      // the offer comes over HTTP, and answer.sdp goes back
```

- **Nothing is negotiated during a call.** A page asks for its places once. Changing who fills them takes one message inside the server, and the page sees one unbroken stream.
- **A change leaves no gap.** Whoever was shown stays until the first whole picture of the next person is there.
- **Everybody gets the size that their line can carry.** If it gets worse, the large picture shrinks first, then the small ones go, the last place first. Sound is not given up.
- **One bad line is one person's problem.** Sound and pictures never wait for a slow viewer.
- **One UDP port is enough for everybody.** A stranger's packets are dropped, and a panic in the Rust library ends one connection and not the program.

## What the page has to do

Offer in this order: the microphone, the camera, and then `recvonly` places for pictures and for voices. The camera comes in three sizes, called `q`, `h` and `f`:

```js
pc.addTransceiver(microphone, { direction: "sendonly" });
pc.addTransceiver(camera, { direction: "sendonly", sendEncodings: [
  { rid: "q", scaleResolutionDownBy: 4, maxBitrate: 150000 },
  { rid: "h", scaleResolutionDownBy: 2, maxBitrate: 500000 },
  { rid: "f", maxBitrate: 2500000 }] });
for (let n = 0; n < 9; n++) pc.addTransceiver("video", { direction: "recvonly" });
for (let n = 0; n < 3; n++) pc.addTransceiver("audio", { direction: "recvonly" });
```

These are the rates of `Rates.usual()`. For other sizes, tell each `Line` with `expect` and the pages with a message of your own; `sender.setParameters` changes them during a call. `Host.watched` names the sizes that somebody watches, so that a page can set the others to `active: false`. `Line.expect(now, hoping: better)` makes `Host.fits` say whether a line could carry the better ones.

Wait until `iceGatheringState` is `complete` before you send the offer.

## Things to know

- **The server can see and hear everything.** It decrypts what it passes on, and encrypts it again for each viewer.
- **Say an address that browsers can reach.** With `0.0.0.0` or behind a router, give the outer address in `announcing`.
- **Some networks block UDP.** They need a relay (TURN), such as `coturn`. This crate has none.
- **It needs a C compiler**, since the encryption library contains C.
- **`Host` is called from the connections' own tasks**, so its methods should only note things down.
- It speaks Opus and VP8, which every browser has. The protocol itself is the work of the Rust library [`str0m`](https://github.com/algesten/str0m). Its names do not appear in the API.

## How it is tested

`calls_tests.finch` holds whole calls through a real port, with stand-ins for browsers. `apps/roost/spike/call` measures real Chrome, 50 people at once, hostile strangers and bad lines.

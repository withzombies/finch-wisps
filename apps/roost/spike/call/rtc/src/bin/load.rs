//! Many people without browsers. Each sends sound and a camera in three sizes, takes
//! nine pictures and three voices, and one after the other speaks.
//!
//! `load <server> <people> <seconds> <threads>`, for example `load 127.0.0.1:8099 50 20 8`
//!
//! Several of them can share a call, each with some of its people:
//! `... <number of the first> <people in all> <when it begins, in ms since 1970>`
use std::io::{Read, Write};
use std::net::{TcpStream, UdpSocket};
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use str0m::change::SdpAnswer;
use str0m::media::{Direction, MediaKind, MediaTime, Mid, Simulcast, SimulcastLayer};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, Input, Output, Rtc};

const PLACES: usize = 9;
const VOICES: usize = 3;
/// Bytes of a picture of each size at 20 a second: 150, 500 and 2,500 kbit/s. A whole
/// one has six times as many.
const SIZES: [(&str, usize); 3] = [("q", 940), ("h", 3100), ("f", 15600)];

struct Person { n: usize, rtc: Rtc, socket: UdpSocket, mic: Mid, camera: Mid, large: Mid, connected: bool, until: Instant, whole: [bool; 3], pictures: u64, sounds: u64, count: u64, late: Vec<u32>, sound_late: Vec<u32>, heard: usize, changes: Vec<(u64, u8)>, shown: u8, received: u64 }

fn micros() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_micros() as u64 }

fn join(server: &str, n: usize) -> Person {
    let route = UdpSocket::bind("0.0.0.0:0").unwrap();
    route.connect(server).unwrap();
    let socket = UdpSocket::bind((route.local_addr().unwrap().ip(), 0)).unwrap();
    let mut rtc = Rtc::builder().set_reordering_size_audio(0).clear_codecs().enable_opus(true, false).enable_vp8(true).build(Instant::now());
    rtc.add_local_candidate(Candidate::host(socket.local_addr().unwrap(), "udp").unwrap());
    let mut change = rtc.sdp_api();
    let mic = change.add_media(MediaKind::Audio, Direction::SendOnly, None, None, None);
    let sizes = Simulcast { send: SIZES.iter().map(|(r, _)| SimulcastLayer::new(r)).collect(), recv: vec![] };
    let camera = change.add_media(MediaKind::Video, Direction::SendOnly, None, None, Some(sizes));
    let places: Vec<Mid> = (0..PLACES).map(|_| change.add_media(MediaKind::Video, Direction::RecvOnly, None, None, None)).collect();
    for _ in 0..VOICES { change.add_media(MediaKind::Audio, Direction::RecvOnly, None, None, None); }
    let (offer, pending) = change.apply().unwrap();
    let body = offer.to_sdp_string();
    let mut tcp = TcpStream::connect(server).unwrap();
    write!(tcp, "POST /join HTTP/1.1\r\nHost: {server}\r\nConnection: close\r\nContent-Type: text/plain\r\nContent-Length: {}\r\n\r\n{body}", body.len()).unwrap();
    let mut reply = String::new();
    tcp.read_to_string(&mut reply).unwrap();
    let sdp = reply.split_once("\r\n\r\n").unwrap().1;
    rtc.sdp_api().accept_answer(pending, SdpAnswer::from_sdp_string(sdp).expect(&reply)).unwrap();
    socket.set_nonblocking(true).unwrap();
    Person { n, rtc, socket, mic, camera, large: places[0], connected: false, until: Instant::now(), whole: [true; 3], pictures: 0, sounds: 0, count: 0, late: vec![], sound_late: vec![], heard: 0, changes: vec![], shown: 255, received: 0 }
}

impl Person {
    fn drain(&mut self) {
        loop {
            match self.rtc.poll_output().unwrap() {
                Output::Timeout(t) => { self.until = t; return }
                Output::Transmit(t) => { let _ = self.socket.send_to(&t.contents, t.destination); }
                Output::Event(Event::Connected) => self.connected = true,
                Output::Event(Event::KeyframeRequest(r)) => { for (n, (rid, _)) in SIZES.iter().enumerate() { if r.rid.is_none_or(|x| x == (*rid).into()) { self.whole[n] = true } } }
                Output::Event(Event::MediaData(d)) => {
                    let now = micros();
                    let sent = |from: usize| u64::from_be_bytes(d.data[from..from + 8].try_into().unwrap());
                    if d.params.spec().codec.is_audio() {
                        if d.data.len() >= 40 { self.sound_late.push(now.saturating_sub(sent(8)) as u32); self.heard += 1; }
                    } else if d.data.len() > 100 {
                        self.late.push(now.saturating_sub(sent(20)) as u32);
                        self.count += 1;
                        if d.mid == self.large && d.data[28] != self.shown { self.shown = d.data[28]; self.changes.push((now, self.shown)); }
                    }
                }
                _ => {}
            }
        }
    }
    fn turn(&mut self) {
        let here = self.socket.local_addr().unwrap();
        let mut buf = [0u8; 2000];
        while let Ok((n, source)) = self.socket.recv_from(&mut buf) {
            self.received += n as u64;
            if let Ok(contents) = (&buf[..n]).try_into() {
                self.rtc.handle_input(Input::Receive(Instant::now(), Receive { proto: Protocol::Udp, source, destination: here, contents })).unwrap();
                self.drain();
            }
        }
        if Instant::now() >= self.until { self.rtc.handle_input(Input::Timeout(Instant::now())).unwrap(); self.drain(); }
    }
    fn send(&mut self, began: Instant, speaks: bool) {
        if !self.connected { return }
        let since = began.elapsed().as_millis() as u64 + self.n as u64 * 7;
        while self.sounds * 20 < since {
            let mut data = vec![5u8; 80];
            data[8..16].copy_from_slice(&micros().to_be_bytes());
            let writer = self.rtc.writer(self.mic).unwrap();
            let pt = writer.payload_params().next().unwrap().pt();
            writer.audio_level(if speaks { -20 } else { -90 }, speaks).write(pt, Instant::now(), MediaTime::new(self.sounds * 960, str0m::media::Frequency::FORTY_EIGHT_KHZ), data).unwrap();
            self.sounds += 1;
            self.drain();
        }
        while self.pictures * 50 < since {
            for (n, (rid, bytes)) in SIZES.iter().enumerate() {
                let whole = std::mem::take(&mut self.whole[n]);
                let mut data = vec![7u8; if whole { bytes * 6 } else { *bytes }];
                let head: [u8; 10] = if whole { [0x10, 0, 0, 0x9d, 0x01, 0x2a, 0x00, 0x05, 0xd0, 0x02] } else { [0x11; 10] };
                data[..10].copy_from_slice(&head);
                data[20..28].copy_from_slice(&micros().to_be_bytes());
                data[28] = self.n as u8;
                let writer = self.rtc.writer(self.camera).unwrap();
                let pt = writer.payload_params().next().unwrap().pt();
                writer.rid((*rid).into()).write(pt, Instant::now(), MediaTime::from_90khz(self.pictures * 4500), data).unwrap();
                self.drain();
            }
            self.pictures += 1;
        }
    }
}

fn at(list: &mut [u32], p: usize) -> f64 { list.sort(); list.get(list.len() * p / 1000).copied().unwrap_or(0) as f64 / 1000.0 }

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let (server, people, seconds, threads) = (&args[0], args[1].parse::<usize>().unwrap(), args[2].parse::<u64>().unwrap(), args[3].parse::<usize>().unwrap());
    let number = |n: usize| args.get(n).map(|a| a.parse::<u64>().unwrap());
    let (offset, total) = (number(4).unwrap_or(0) as usize, number(5).map_or(people, |t| t as usize));
    let mut all: Vec<Person> = (0..people).map(|n| join(server, offset + n)).collect();
    if let Some(when) = number(6) { std::thread::sleep(Duration::from_micros((when * 1000).saturating_sub(micros()))) }
    let (began, ready) = (Instant::now(), Duration::from_secs(6));
    // One after the other speaks for three seconds.
    let speaker = |since: Duration| since.checked_sub(ready).map(|s| (s.as_secs() / 3) as usize % total);
    let first = micros() + ready.as_micros() as u64;
    let done = Mutex::new(vec![]);
    std::thread::scope(|s| {
        while !all.is_empty() {
            let mut mine: Vec<Person> = all.drain(..people.div_ceil(threads).min(all.len())).collect();
            let done = &done;
            s.spawn(move || {
                let mut is_counting = false;
                while began.elapsed() < ready + Duration::from_secs(seconds) {
                    let who = speaker(began.elapsed());
                    if who.is_some() && !is_counting { is_counting = true; for c in &mut mine { c.late.clear(); c.sound_late.clear(); c.count = 0; c.heard = 0; c.received = 0; } }
                    for c in &mut mine { c.turn(); let speaks = who == Some(c.n); c.send(began, speaks); }
                    std::thread::sleep(Duration::from_micros(500));
                }
                done.lock().unwrap().extend(mine);
            });
        }
    });
    let mut done = done.into_inner().unwrap();
    let mut switches = vec![];
    let mut missed = 0;
    for turn in 0..seconds / 3 {
        let (when, who) = (first + turn * 3_000_000, (turn as usize % total) as u8);
        for c in &done {
            if c.n as u8 == who { continue }
            match c.changes.iter().find(|(t, w)| *w == who && *t >= when && *t < when + 3_000_000) { Some((t, _)) => switches.push((t - when) as u32),
                // Whoever was on the large place already needs no switch.
                None if c.changes.iter().rfind(|(t, _)| *t < when).is_some_and(|(_, w)| *w == who) => {}
                None => missed += 1,
            }
        }
    }
    let connected = done.iter().filter(|c| c.connected).count();
    let mut late: Vec<u32> = done.iter().flat_map(|c| c.late.iter().copied()).collect();
    let mut sound: Vec<u32> = done.iter().flat_map(|c| c.sound_late.iter().copied()).collect();
    let fewest = done.iter().map(|c| c.count).min().unwrap() as f64 / seconds as f64;
    let quietest = done.iter().map(|c| c.heard).min().unwrap() as f64 / seconds as f64;
    let mbits = done.iter().map(|c| c.received).sum::<u64>() as f64 * 8.0 / seconds as f64 / 1e6;
    println!("{people} people, {connected} connected, server sends them {mbits:.1} Mbit/s");
    println!("  pictures late ms: half {:.1}, 99% {:.1}, worst {:.1}; fewest a second to one person {fewest:.0} of {}", at(&mut late, 500), at(&mut late, 990), at(&mut late, 999), (total - 1).min(PLACES) * 20);
    println!("  sound late ms: half {:.1}, 99% {:.1}, worst {:.1}; fewest a second to one person {quietest:.0}", at(&mut sound, 500), at(&mut sound, 990), at(&mut sound, 999));
    println!("  switches: half {:.0} ms, 99% {:.0}, missed {missed} of {}", at(&mut switches, 500), at(&mut switches, 990), switches.len() + missed);
}

//! One sender and many watchers without a browser. Says how much arrived and how
//! late. `load <watchers> <seconds>`
use std::io::{Read, Write};
use std::net::{TcpStream, UdpSocket};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use str0m::change::SdpAnswer;
use str0m::media::{Direction, MediaKind, MediaTime, Mid};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, Input, Output, Rtc};

struct Client { rtc: Rtc, socket: UdpSocket, video: Mid, connected: bool, until: Instant, late: Vec<u32>, frames: usize }

fn micros() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_micros() as u64 }

fn join(path: &str, dir: Direction) -> Client {
    let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
    let mut rtc = Rtc::builder().clear_codecs().enable_opus(true, false).enable_vp8(true).build(Instant::now());
    rtc.add_local_candidate(Candidate::host(socket.local_addr().unwrap(), "udp").unwrap());
    let mut change = rtc.sdp_api();
    change.add_media(MediaKind::Audio, dir, None, None, None);
    let video = change.add_media(MediaKind::Video, dir, None, None, None);
    let (offer, pending) = change.apply().unwrap();
    let body = offer.to_sdp_string();
    let mut tcp = TcpStream::connect("127.0.0.1:8099").unwrap();
    write!(tcp, "POST {path} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\nContent-Type: text/plain\r\nContent-Length: {}\r\n\r\n{body}", body.len()).unwrap();
    let mut reply = String::new();
    tcp.read_to_string(&mut reply).unwrap();
    let sdp = reply.split_once("\r\n\r\n").unwrap().1;
    rtc.sdp_api().accept_answer(pending, SdpAnswer::from_sdp_string(sdp).expect(&reply)).unwrap();
    socket.set_nonblocking(true).unwrap();
    Client { rtc, socket, video, connected: false, until: Instant::now(), late: vec![], frames: 0 }
}

impl Client {
    fn drain(&mut self) {
        loop {
            match self.rtc.poll_output().unwrap() {
                Output::Timeout(t) => { self.until = t; return }
                Output::Transmit(t) => { let _ = self.socket.send_to(&t.contents, t.destination); }
                Output::Event(Event::Connected) => self.connected = true,
                Output::Event(Event::MediaData(d)) => {
                    if d.data.len() > 100 {
                        let sent = u64::from_be_bytes(d.data[20..28].try_into().unwrap());
                        self.late.push(micros().saturating_sub(sent) as u32);
                        self.frames += 1;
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
            if let Ok(contents) = (&buf[..n]).try_into() {
                self.rtc.handle_input(Input::Receive(Instant::now(), Receive { proto: Protocol::Udp, source, destination: here, contents })).unwrap();
                self.drain();
            }
        }
        if Instant::now() >= self.until { self.rtc.handle_input(Input::Timeout(Instant::now())).unwrap(); self.drain(); }
    }
}

fn main() {
    let args: Vec<u64> = std::env::args().skip(1).map(|a| a.parse().unwrap()).collect();
    let (watchers, seconds) = (args[0] as usize, args[1]);
    let mut sender = join("/send", Direction::SendOnly);
    let mut all: Vec<Client> = (0..watchers).map(|_| join("/watch", Direction::RecvOnly)).collect();
    let results = Arc::new(Mutex::new((vec![], vec![], 0usize)));
    let ready = Instant::now() + Duration::from_secs(4);
    let stop = ready + Duration::from_secs(seconds);
    let threads = 6;
    std::thread::scope(|s| {
        while !all.is_empty() {
            let size = watchers.div_ceil(threads).min(all.len());
            let mut mine: Vec<Client> = all.drain(..size).collect();
            let results = results.clone();
            s.spawn(move || {
                while Instant::now() < stop + Duration::from_millis(300) { for c in &mut mine { c.turn(); } std::thread::sleep(Duration::from_micros(300)); }
                let mut r = results.lock().unwrap();
                for c in mine { r.0.extend(c.late); r.1.push(c.frames); r.2 += c.connected as usize; }
            });
        }
        let (mut n, mut due) = (0u64, ready);
        while Instant::now() < stop {
            sender.turn();
            if sender.connected && Instant::now() >= due {
                due += Duration::from_millis(40);
                // About 1 Mbit/s at 25 pictures a second. Every picture is whole.
                let mut data = vec![7u8; 5000];
                data[..10].copy_from_slice(&[0x10, 0, 0, 0x9d, 0x01, 0x2a, 0x00, 0x05, 0xd0, 0x02]);
                data[20..28].copy_from_slice(&micros().to_be_bytes());
                let video = sender.video;
                let writer = sender.rtc.writer(video).unwrap();
                let pt = writer.payload_params().next().unwrap().pt();
                writer.write(pt, Instant::now(), MediaTime::from_90khz(n * 3600), data).unwrap();
                sender.drain();
                n += 1;
            }
            std::thread::sleep(Duration::from_micros(200));
        }
        println!("sent {n}");
    });
    let mut r = results.lock().unwrap();
    r.0.sort();
    let at = |p: usize| r.0.get(r.0.len() * p / 1000).copied().unwrap_or(0) as f64 / 1000.0;
    println!("{watchers} watchers, {} connected, fewest pictures {}, most {}, delay ms: half {:.1}, 95% {:.1}, 99% {:.1}, worst {:.1}",
        r.2, r.1.iter().min().unwrap(), r.1.iter().max().unwrap(), at(500), at(950), at(990), *r.0.last().unwrap_or(&0) as f64 / 1000.0);
}

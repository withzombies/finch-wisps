//! One connection to a browser, for Finch. It does no networking and knows no
//! clock but `Instant::now`. Finch gives it packets and asks what to do next.
//!
//! A page has a microphone, a camera and a fixed number of places for what others
//! send. Who fills a place changes without the page being told.

use std::collections::HashMap;
use std::net::SocketAddr;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::LazyLock;
use std::time::{Duration, Instant};

use str0m::bwe::{Bitrate, BweKind};
use str0m::change::{SdpAnswer, SdpOffer, SdpPendingOffer};
use str0m::media::{Direction, Frequency, KeyframeRequestKind, MediaData, MediaKind, MediaTime, Mid, Rid, Simulcast, SimulcastLayer};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, IceConnectionState, Input, Output, Rtc};

pub struct Peer {
    rtc: Rtc,
    here: SocketAddr,
    camera: Option<Mid>,
    pictures: Vec<Place>,
    voices: Vec<Place>,
    /// Whom places should show that the page has not named yet, by kind and number.
    early: HashMap<(bool, usize), i64>,
    packet: Vec<u8>,
    destination: String,
    frame: Option<Frame>,
    asked: i64,
    estimate: i64,
    /// What the page could use, and when the estimate last moved.
    desired: i64,
    moved: Instant,
    until: Instant,
    is_broken: bool,
    // Only of a caller in a test.
    microphone: Option<Mid>,
    offer: String,
    pending: Option<SdpPendingOffer>,
}

/// An estimate that has not moved for this long, though the page could use more, is stuck.
/// `str0m` then takes the last thing it measured for all that the line can carry, and
/// measures nothing more for a minute, even on the best of lines. See `look_again`.
const STUCK: Duration = Duration::from_secs(5);

/// Where the page shows or plays what somebody else sends.
struct Place {
    mid: Mid,
    wanted: Option<i64>,
    shown: Option<(i64, Option<Rid>)>,
    /// A picture was lost, so the next ones cannot be drawn until a whole one.
    needs_whole: bool,
    /// What to add to the source's time, and the last time and moment sent.
    shift: i64,
    last: Option<(i64, Instant)>,
}

/// A piece of sound or one picture. Its bytes stay in Rust, however many get it.
pub struct Frame(MediaData);

impl Frame {
    pub fn is_video(&self) -> bool { self.0.params.spec().codec.is_video() }
    /// Which size of the camera this is, or "" if there is only one.
    pub fn layer(&self) -> String { self.0.rid.map(|r| r.to_string()).unwrap_or_default() }
    pub fn is_whole(&self) -> bool { self.0.is_keyframe() }
    pub fn bytes(&self) -> i64 { self.0.data.len() as i64 }
    /// Who sent it, if it is from a test.
    pub fn who(&self) -> i64 { self.0.data.get(10).copied().unwrap_or(0) as i64 }
    /// Nothing is missing between this and the one before.
    pub fn follows(&self) -> bool { self.0.contiguous }
    /// 0 is as loud as can be and 127 is silence.
    pub fn quietness(&self) -> i64 { self.0.ext_vals.audio_level.map_or(127, |l| -(l as i64)) }
}

static BEGAN: LazyLock<Instant> = LazyLock::new(Instant::now);

fn text(e: impl std::fmt::Display) -> String { e.to_string() }

impl Peer {
    /// How many threads can really run at once.
    pub fn processors() -> i64 { std::thread::available_parallelism().map_or(1, |n| n.get() as i64) }

    /// Milliseconds on a clock that nobody sets, so that it never jumps. Far from 0, so
    /// that 0 can mean long ago.
    pub fn clock() -> i64 { 1_000_000_000 + BEGAN.elapsed().as_millis() as i64 }

    pub fn open(here: &str) -> Result<Peer, String> {
        let here: SocketAddr = here.parse().map_err(text)?;
        let now = Instant::now();
        let mut rtc = Rtc::builder()
            // No "ICE lite", though the server can be reached by itself: that would send
            // pictures to any address in whose name somebody sends a check. This way the
            // address has to answer first.
            .clear_codecs()
            .enable_opus(true, false)
            .enable_vp8(true)
            // Waiting for a lost packet would hold back all sound after it, for everybody.
            .set_reordering_size_audio(0)
            .enable_bwe(Some(Bitrate::kbps(1500)))
            .build(now);
        rtc.add_local_candidate(Candidate::host(here, "udp").map_err(text)?);
        Ok(Peer { rtc, here, camera: None, pictures: vec![], voices: vec![], early: HashMap::new(), packet: vec![], destination: String::new(), frame: None, asked: 0, estimate: 0, desired: 0, moved: now, until: now, is_broken: false, microphone: None, offer: String::new(), pending: None })
    }

    /// The other side, as a browser would be: one that sends sound and a camera in
    /// three sizes and has these places. Only for tests.
    pub fn calling(here: &str, places: i64, voices: i64) -> Result<Peer, String> {
        let mut peer = Peer::open(here)?;
        let here = peer.here;
        peer.rtc = Rtc::builder().clear_codecs().enable_opus(true, false).enable_vp8(true).build(Instant::now());
        peer.rtc.add_local_candidate(Candidate::host(here, "udp").map_err(text)?);
        let mut change = peer.rtc.sdp_api();
        peer.microphone = Some(change.add_media(MediaKind::Audio, Direction::SendOnly, None, None, None));
        let sizes = Simulcast { send: ["q", "h", "f"].map(SimulcastLayer::new).into(), recv: vec![] };
        peer.camera = Some(change.add_media(MediaKind::Video, Direction::SendOnly, None, None, Some(sizes)));
        for _ in 0..places { change.add_media(MediaKind::Video, Direction::RecvOnly, None, None, None); }
        for _ in 0..voices { change.add_media(MediaKind::Audio, Direction::RecvOnly, None, None, None); }
        let (offer, pending) = change.apply().ok_or("nothing to offer")?;
        peer.offer = offer.to_sdp_string();
        peer.pending = Some(pending);
        Ok(peer)
    }

    pub fn offer(&self) -> &str { &self.offer }

    pub fn answered(&mut self, answer: &str) -> Result<(), String> {
        let pending = self.pending.take().ok_or("no offer waits")?;
        self.rtc.sdp_api().accept_answer(pending, SdpAnswer::from_sdp_string(answer).map_err(text)?).map_err(text)
    }

    /// Send 20 ms of sound, or a picture of one size with `bytes` bytes, taken `ms` after
    /// the first. Nobody could play it: it only says who sent it.
    pub fn pretend(&mut self, layer: &str, ms: i64, who: i64, is_whole: bool, bytes: i64) -> Result<(), String> {
        let mut data = vec![if is_whole { 0x10 } else { 0x11 }, 0, 0, 0x9d, 0x01, 0x2a, 0x00, 0x05, 0xd0, 0x02, who as u8];
        data.resize(bytes as usize, 1);
        let is_video = !layer.is_empty();
        let Some(writer) = self.rtc.writer(if is_video { self.camera } else { self.microphone }.ok_or("no camera")?) else { return Ok(()) };
        let pt = writer.payload_params().next().ok_or("no format")?.pt();
        let (writer, time) = if is_video {
            (writer.rid(layer.into()), MediaTime::from_90khz(ms as u64 * 90))
        } else {
            (writer.audio_level(if is_whole { -20 } else { -90 }, is_whole), MediaTime::new(ms as u64 * 48, Frequency::FORTY_EIGHT_KHZ))
        };
        writer.write(pt, Instant::now(), time, data).map_err(text)
    }

    /// A panic in the library costs this connection and no other.
    fn careful<T>(&mut self, work: impl FnOnce(&mut Peer) -> Result<T, String>) -> Result<T, String> {
        if self.is_broken { return Err("this connection broke earlier".into()) }
        catch_unwind(AssertUnwindSafe(|| work(self))).unwrap_or_else(|_| {
            self.is_broken = true;
            Err("the library panicked".into())
        })
    }

    /// The name that the first packets of this connection carry.
    pub fn name(&mut self) -> String { self.rtc.direct_api().local_ice_credentials().ufrag }

    pub fn accept(&mut self, offer: &str) -> Result<String, String> {
        self.careful(|me| {
            // The page finds the server, and then its address is known. To the ones it only
            // claims to have, nothing is sent.
            let offer: String = offer.split_inclusive('\n').filter(|line| !line.starts_with("a=candidate:")).collect();
            let offer = SdpOffer::from_sdp_string(&offer).map_err(text)?;
            Ok(me.rtc.sdp_api().accept_offer(offer).map_err(text)?.to_sdp_string())
        })
    }

    pub fn receive(&mut self, source: &str, data: &[u8]) -> Result<(), String> {
        let source = source.parse().map_err(text)?;
        self.careful(|me| {
            let Ok(contents) = data.try_into() else { return Ok(()) };
            let input = Input::Receive(Instant::now(), Receive { proto: Protocol::Udp, source, destination: me.here, contents });
            me.rtc.handle_input(input).map_err(text)
        })
    }

    pub fn tick(&mut self) -> Result<(), String> {
        let now = Instant::now();
        self.careful(|me| {
            me.look_again(now);
            me.rtc.handle_input(Input::Timeout(now)).map_err(text)
        })
    }

    /// Begin the estimate again from where it is if it is stuck. The library then tries
    /// at once whether the line can carry more.
    fn look_again(&mut self, now: Instant) {
        let is_stuck = self.estimate > 0 && self.estimate < self.desired && now.saturating_duration_since(self.moved) >= STUCK;
        if !is_stuck { return }
        self.moved = now;
        self.rtc.bwe().reset((self.estimate as u64).into());
    }

    /// 0: nothing until `wait_ms`, 1: send `packet`, 2: take `frame`, 3: the place
    /// `asked` needs a whole picture, 4: connected, 5: over, 6: a new `estimate`.
    pub fn next(&mut self) -> Result<i64, String> { self.careful(Peer::poll) }

    fn poll(&mut self) -> Result<i64, String> {
        loop {
            if !self.rtc.is_alive() { return Ok(5) }
            match self.rtc.poll_output().map_err(text)? {
                Output::Timeout(until) => { self.until = until; return Ok(0) }
                Output::Transmit(t) => {
                    self.packet = t.contents.to_vec();
                    self.destination = t.destination.to_string();
                    return Ok(1);
                }
                Output::Event(event) => match event {
                    Event::MediaAdded(m) => {
                        let is_video = m.kind == MediaKind::Video;
                        let number = self.places(is_video).len();
                        let wanted = if m.direction.is_sending() { self.early.remove(&(is_video, number)) } else { None };
                        let place = Place { mid: m.mid, wanted, shown: None, needs_whole: true, shift: 0, last: None };
                        match (m.kind, m.direction.is_sending()) {
                            (MediaKind::Audio, true) => self.voices.push(place),
                            (MediaKind::Video, true) => self.pictures.push(place),
                            (MediaKind::Video, false) => self.camera = Some(m.mid),
                            _ => {}
                        }
                    }
                    Event::MediaData(data) => { self.frame = Some(Frame(data)); return Ok(2) }
                    Event::KeyframeRequest(r) => {
                        if self.microphone.is_some() { self.asked = 0; return Ok(3) }
                        if let Some(n) = self.pictures.iter().position(|p| p.mid == r.mid) { self.asked = n as i64; return Ok(3) }
                    }
                    Event::EgressBitrateEstimate(BweKind::Twcc { estimate, .. }) => {
                        self.estimate = estimate.as_u64() as i64;
                        self.moved = Instant::now();
                        return Ok(6);
                    }
                    Event::Connected => return Ok(4),
                    Event::IceConnectionStateChange(IceConnectionState::Disconnected) => return Ok(5),
                    _ => {}
                },
            }
        }
    }

    pub fn wait_ms(&self) -> i64 { self.until.saturating_duration_since(Instant::now()).as_millis().min(1000) as i64 }
    pub fn packet(&self) -> &[u8] { &self.packet }
    pub fn destination(&self) -> &str { &self.destination }
    pub fn frame(&mut self) -> Option<Frame> { self.frame.take() }
    pub fn asked(&self) -> i64 { self.asked }
    pub fn estimate(&self) -> i64 { self.estimate }
    pub fn picture_places(&self) -> i64 { self.pictures.len() as i64 }

    /// What this page needs at the least and what it could use, in bits a second. The
    /// library tries whether the line can take more only up to `desired`.
    pub fn set_rates(&mut self, least: i64, desired: i64) {
        self.desired = desired;
        self.rtc.bwe().set_bitrate((least as u64).into(), (desired as u64).into());
    }

    /// Whom a place should show from now on. The one before stays until then. This may
    /// come before the page has named the place.
    pub fn aim(&mut self, is_video: bool, place: i64, source: i64) {
        let number = place as usize;
        if let Some(p) = self.places(is_video).get_mut(number) { p.wanted = Some(source) } else { self.early.insert((is_video, number), source); }
    }

    pub fn clear(&mut self, is_video: bool, place: i64) {
        self.early.remove(&(is_video, place as usize));
        if let Some(p) = self.places(is_video).get_mut(place as usize) { p.wanted = None; p.shown = None; }
    }

    fn places(&mut self, is_video: bool) -> &mut Vec<Place> { if is_video { &mut self.pictures } else { &mut self.voices } }

    /// 0: not sent, 1: sent, 2: sent, and the place now shows somebody else. 3: not sent, since a
    /// whole picture has to come first. That one may be lost, so ask for another.
    pub fn forward(&mut self, place: i64, source: i64, frame: &Frame) -> Result<i64, String> {
        self.careful(|me| me.write(place, source, frame))
    }

    fn write(&mut self, place: i64, source: i64, frame: &Frame) -> Result<i64, String> {
        let is_video = frame.is_video();
        let data = &frame.0;
        let list = if is_video { &mut self.pictures } else { &mut self.voices };
        let Some(p) = list.get_mut(place as usize) else { return Ok(0) };
        let origin = (source, data.rid);
        let is_new = p.shown != Some(origin);
        let is_other = p.shown.is_none_or(|(s, _)| s != source);
        // Whoever is still shown may change to another size while the next one is awaited.
        if is_other && p.wanted != Some(source) { return Ok(0) }
        if is_video {
            if !is_new && !data.contiguous { p.needs_whole = true }
            if (is_new || p.needs_whole) && !data.is_keyframe() { return Ok(3) }
        }

        // The page has to see one unbroken clock, so a new source continues where the
        // last one stopped, later by as much time as really passed.
        let time = data.time.numer() as i64;
        let rate = data.time.denom() as i64;
        if is_new {
            p.shift = match p.last {
                Some((last, when)) => last + ((data.network_time.saturating_duration_since(when).as_micros() as i64 * rate) / 1_000_000).max(1) - time,
                None => 0,
            };
        }
        let sent = time + p.shift;
        // Sound that comes after its successor is too late.
        if !is_video && p.last.is_some_and(|(last, _)| sent <= last) { return Ok(0) }
        let Some(writer) = self.rtc.writer(p.mid) else { return Ok(0) };
        let Some(pt) = writer.match_params(data.params) else { return Ok(0) };
        let writer = if is_video { writer } else { writer.start_of_talkspurt(is_new || data.audio_start_of_talk_spurt) };
        if writer.write(pt, data.network_time, MediaTime::new(sent as u64, data.time.frequency()), data.data.clone()).is_err() {
            p.needs_whole = true;
            return Ok(0);
        }
        p.needs_whole = false;
        p.shown = Some(origin);
        p.last = Some((sent, data.network_time));
        Ok(if is_other { 2 } else { 1 })
    }

    /// Ask the page for a whole picture of one size of its camera.
    pub fn ask_picture(&mut self, layer: &str) {
        let Some(mid) = self.camera else { return };
        let layer = if layer.is_empty() { None } else { Some(layer.into()) };
        if let Some(mut writer) = self.rtc.writer(mid) { let _ = writer.request_keyframe(layer, KeyframeRequestKind::Pli); }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_panic_ends_one_connection_only() {
        let mut peer = Peer::open("127.0.0.1:5000").unwrap();
        assert!(peer.next().is_ok());
        assert!(peer.careful::<()>(|_| panic!("on purpose")).is_err());
        assert!(peer.next().is_err() && peer.tick().is_err() && peer.receive("127.0.0.1:1", &[1]).is_err());
        assert!(Peer::open("127.0.0.1:5000").unwrap().next().is_ok());
    }

    #[test]
    fn a_stuck_estimate_begins_again_only_if_more_is_wanted() {
        let mut peer = Peer::open("127.0.0.1:5000").unwrap();
        let begins_again = |peer: &mut Peer, estimate: i64, still: Duration| {
            peer.estimate = estimate;
            let now = peer.moved + still;
            peer.look_again(now);
            peer.moved == now
        };
        peer.set_rates(0, 5_000_000);
        assert!(!begins_again(&mut peer, 4_000_000, STUCK - Duration::from_millis(1)));
        assert!(begins_again(&mut peer, 4_000_000, STUCK));
        assert!(!begins_again(&mut peer, 5_000_000, STUCK) && !begins_again(&mut peer, 0, STUCK));
        peer.set_rates(0, 0);
        assert!(!begins_again(&mut peer, 4_000_000, STUCK));
    }

    fn pass_on(from: &mut Peer, address: &str, to: &mut Peer) {
        from.tick().unwrap();
        loop {
            match from.next().unwrap() {
                0 => return,
                1 => to.receive(address, from.packet()).unwrap(),
                _ => {}
            }
        }
    }

    // Somebody may speak already while another page is still connecting.
    #[test]
    fn a_place_can_be_given_away_before_it_has_a_name() {
        let mut caller = Peer::calling("127.0.0.1:5001", 2, 3).unwrap();
        let mut peer = Peer::open("127.0.0.1:5000").unwrap();
        for (is_video, place, source) in [(false, 0, 7), (false, 1, 8), (true, 1, 9)] { peer.aim(is_video, place, source) }
        peer.clear(false, 1);
        let answer = peer.accept(&caller.offer().to_string()).unwrap();
        caller.answered(&answer).unwrap();
        // The places get their names once both are connected.
        let late = Instant::now() + Duration::from_secs(20);
        while peer.voices.is_empty() {
            assert!(Instant::now() < late);
            pass_on(&mut caller, "127.0.0.1:5001", &mut peer);
            pass_on(&mut peer, "127.0.0.1:5000", &mut caller);
            std::thread::sleep(Duration::from_millis(1));
        }
        let wanted = |list: &Vec<Place>| list.iter().map(|p| p.wanted).collect::<Vec<_>>();
        assert_eq!(wanted(&peer.voices), [Some(7), None, None]);
        assert_eq!(wanted(&peer.pictures), [None, Some(9)]);
    }
}

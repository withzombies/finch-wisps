//! One participant's connection, for Finch. It does no networking and knows no
//! clock but `Instant::now`. Finch gives it packets and asks what to do next.
//!
//! A page has a microphone, a camera and a fixed number of places for what others
//! send. Who fills a place changes without the page being told.

use std::net::SocketAddr;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::time::Instant;

use str0m::bwe::{Bitrate, BweKind};
use str0m::change::SdpOffer;
use str0m::media::{KeyframeRequestKind, MediaData, MediaKind, MediaTime, Mid, Rid};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, IceConnectionState, Input, Output, Rtc};

pub struct Peer {
    rtc: Rtc,
    here: SocketAddr,
    camera: Option<Mid>,
    pictures: Vec<Place>,
    voices: Vec<Place>,
    packet: Vec<u8>,
    destination: String,
    frame: Option<Frame>,
    asked: i64,
    estimate: i64,
    until: Instant,
    is_broken: bool,
}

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
    /// Nothing is missing between this and the one before.
    pub fn follows(&self) -> bool { self.0.contiguous }
    /// 0 is as loud as can be and 127 is silence.
    pub fn quietness(&self) -> i64 { self.0.ext_vals.audio_level.map_or(127, |l| -(l as i64)) }
}

fn text(e: impl std::fmt::Display) -> String { e.to_string() }

impl Peer {
    pub fn open(here: &str) -> Result<Peer, String> {
        let here: SocketAddr = here.parse().map_err(text)?;
        let now = Instant::now();
        let mut rtc = Rtc::builder()
            .set_ice_lite(true)
            .clear_codecs()
            .enable_opus(true, false)
            .enable_vp8(true)
            // Waiting for a lost packet would hold back all sound after it, for everybody.
            .set_reordering_size_audio(0)
            .enable_bwe(Some(Bitrate::kbps(1500)))
            .build(now);
        rtc.add_local_candidate(Candidate::host(here, "udp").map_err(text)?);
        Ok(Peer { rtc, here, camera: None, pictures: vec![], voices: vec![], packet: vec![], destination: String::new(), frame: None, asked: 0, estimate: 0, until: now, is_broken: false })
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
            let offer = SdpOffer::from_sdp_string(offer).map_err(text)?;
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
        self.careful(|me| me.rtc.handle_input(Input::Timeout(Instant::now())).map_err(text))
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
                        let place = Place { mid: m.mid, wanted: None, shown: None, needs_whole: true, shift: 0, last: None };
                        match (m.kind, m.direction.is_sending()) {
                            (MediaKind::Audio, true) => self.voices.push(place),
                            (MediaKind::Video, true) => self.pictures.push(place),
                            (MediaKind::Video, false) => self.camera = Some(m.mid),
                            _ => {}
                        }
                    }
                    Event::MediaData(data) => { self.frame = Some(Frame(data)); return Ok(2) }
                    Event::KeyframeRequest(r) => {
                        if let Some(n) = self.pictures.iter().position(|p| p.mid == r.mid) { self.asked = n as i64; return Ok(3) }
                    }
                    Event::EgressBitrateEstimate(BweKind::Twcc { estimate, .. }) => { self.estimate = estimate.as_u64() as i64; return Ok(6) }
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
        self.rtc.bwe().set_bitrate((least as u64).into(), (desired as u64).into());
    }

    /// Whom a place should show from now on. The one before stays until then.
    pub fn aim(&mut self, is_video: bool, place: i64, source: i64) {
        if let Some(p) = self.places(is_video).get_mut(place as usize) { p.wanted = Some(source) }
    }

    pub fn clear(&mut self, is_video: bool, place: i64) {
        if let Some(p) = self.places(is_video).get_mut(place as usize) { p.wanted = None; p.shown = None; }
    }

    fn places(&mut self, is_video: bool) -> &mut Vec<Place> { if is_video { &mut self.pictures } else { &mut self.voices } }

    /// 0: not sent, 1: sent, 2: sent, and the place now shows somebody else.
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
        if is_new && p.wanted != Some(source) { return Ok(0) }
        if is_video {
            if !is_new && !data.contiguous { p.needs_whole = true }
            if (is_new || p.needs_whole) && !data.is_keyframe() { return Ok(0) }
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
}

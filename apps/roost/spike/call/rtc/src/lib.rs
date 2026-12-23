//! One participant's connection, for Finch. It does no networking and knows no
//! clock but `Instant::now`. Finch gives it packets and asks what to do next.

use std::net::SocketAddr;
use std::time::Instant;

use str0m::change::SdpOffer;
use str0m::media::{KeyframeRequestKind, MediaData, MediaKind, Mid};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, IceConnectionState, Input, Output, Rtc};

pub struct Peer {
    rtc: Rtc,
    here: SocketAddr,
    audio: Option<Mid>,
    video: Option<Mid>,
    packet: Vec<u8>,
    destination: String,
    frame: Option<Frame>,
    until: Instant,
}

/// A piece of sound or one picture. Its bytes stay in Rust, however many get it.
pub struct Frame(MediaData);

impl Frame {
    pub fn size(&self) -> i64 { self.0.data.len() as i64 }
    /// Which size of the camera this is, or "" if there is only one.
    pub fn layer(&self) -> String { self.0.rid.map(|r| r.to_string()).unwrap_or_default() }
    pub fn is_video(&self) -> bool { self.0.params.spec().codec.is_video() }
}

fn text(e: impl std::fmt::Display) -> String { e.to_string() }

impl Peer {
    pub fn open(here: &str) -> Result<Peer, String> {
        let here: SocketAddr = here.parse().map_err(text)?;
        let now = Instant::now();
        let mut rtc = Rtc::builder().set_ice_lite(true).clear_codecs().enable_opus(true, false).enable_vp8(true).build(now);
        rtc.add_local_candidate(Candidate::host(here, "udp").map_err(text)?);
        Ok(Peer { rtc, here, audio: None, video: None, packet: vec![], destination: String::new(), frame: None, until: now })
    }

    pub fn accept(&mut self, offer: &str) -> Result<String, String> {
        let offer = SdpOffer::from_sdp_string(offer).map_err(text)?;
        Ok(self.rtc.sdp_api().accept_offer(offer).map_err(text)?.to_sdp_string())
    }

    pub fn receive(&mut self, source: &str, data: &[u8]) -> Result<(), String> {
        let source = source.parse().map_err(text)?;
        let Ok(contents) = data.try_into() else { return Ok(()) };
        let input = Input::Receive(Instant::now(), Receive { proto: Protocol::Udp, source, destination: self.here, contents });
        self.rtc.handle_input(input).map_err(text)
    }

    pub fn tick(&mut self) -> Result<(), String> { self.rtc.handle_input(Input::Timeout(Instant::now())).map_err(text) }

    /// 0: nothing until `wait_ms`, 1: send `packet`, 2: take `frame`, 3: the other
    /// side needs a whole picture, 4: connected, 5: over.
    pub fn next(&mut self) -> Result<i64, String> {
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
                    Event::MediaAdded(m) => match m.kind {
                        MediaKind::Audio => self.audio = Some(m.mid),
                        MediaKind::Video => self.video = Some(m.mid),
                    },
                    Event::MediaData(data) => { self.frame = Some(Frame(data)); return Ok(2) }
                    Event::KeyframeRequest(_) => return Ok(3),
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

    /// Send what somebody else sent. False if this side did not ask for that kind.
    pub fn forward(&mut self, frame: &Frame) -> Result<bool, String> {
        let Some(mid) = (if frame.is_video() { self.video } else { self.audio }) else { return Ok(false) };
        let Some(writer) = self.rtc.writer(mid) else { return Ok(false) };
        let Some(pt) = writer.match_params(frame.0.params) else { return Ok(false) };
        writer.write(pt, frame.0.network_time, frame.0.time, frame.0.data.clone()).map_err(text)?;
        Ok(true)
    }

    pub fn ask_picture(&mut self) {
        let Some(mid) = self.video else { return };
        if let Some(mut writer) = self.rtc.writer(mid) {
            for layer in [None, Some("q".into()), Some("h".into()), Some("f".into())] { let _ = writer.request_keyframe(layer, KeyframeRequestKind::Pli); }
        }
    }
}

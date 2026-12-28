///|
/// Chronological wire events recorded during a single Sockcase conversation.
#derive(Eq, Debug)
pub(all) enum WireEvent {
  Tx(step~ : Int32, bytes~ : Bytes)
  Rx(bytes~ : Bytes)
  HalfClosed(step~ : Int32)
  QuietElapsed(step~ : Int32, ms~ : Int32)
  Captured(step~ : Int32, name~ : String, value~ : String)
  Failed(step~ : Int32, reason~ : String, detail~ : String?)
}

///|
/// Full wire-level execution transcript for diagnostics, reports, and offline replay.
struct Transcript {
  case_name : String
  events : Array[WireEvent]
  inbound_chunks : Array[Bytes]
}

///|
/// Create an empty transcript for `case_name`.
pub fn Transcript::new(case_name : String) -> Transcript {
  { case_name, events: [], inbound_chunks: [], }
}

///|
/// Record an outbound write event.
pub fn Transcript::record_tx(
  self : Transcript,
  step : Int32,
  bytes : Bytes,
) -> Unit {
  self.events.push(Tx(step~, bytes~))
}

///|
/// Record an inbound socket/memory chunk.
pub fn Transcript::record_rx(self : Transcript, bytes : Bytes) -> Unit {
  if !bytes.is_empty() {
    self.events.push(Rx(bytes~))
    self.inbound_chunks.push(bytes)
  }
}

///|
/// Record a client-side half-close event.
pub fn Transcript::record_half_close(self : Transcript, step : Int32) -> Unit {
  self.events.push(HalfClosed(step~))
}

///|
/// Record a satisfied quiet interval.
pub fn Transcript::record_quiet(
  self : Transcript,
  step : Int32,
  ms : Int32,
) -> Unit {
  self.events.push(QuietElapsed(step~, ms~))
}

///|
/// Record a captured variable assignment.
pub fn Transcript::record_capture(
  self : Transcript,
  step : Int32,
  name : String,
  value : String,
) -> Unit {
  self.events.push(Captured(step~, name~, value~))
}

///|
/// Record a terminal failure and optional hex-ASCII diff detail.
pub fn Transcript::record_failure(
  self : Transcript,
  step : Int32,
  reason : String,
  detail : String?,
) -> Unit {
  self.events.push(Failed(step~, reason~, detail~))
}

///|
/// Return the case name associated with this transcript.
pub fn Transcript::case_name(self : Transcript) -> String {
  self.case_name
}

///|
/// Return the chronological list of wire events.
pub fn Transcript::events(self : Transcript) -> Array[WireEvent] {
  self.events
}

///|
/// Return the raw inbound byte chunks in arrival order (suitable for `sockcase replay`).
pub fn Transcript::inbound_chunks(self : Transcript) -> Array[Bytes] {
  self.inbound_chunks
}

///|
/// Render a human-readable hex-ASCII wire trace of the session.
pub fn Transcript::format_trace(self : Transcript) -> String {
  let lines : Array[String] = ["--- trace: \{self.case_name} ---"]
  for ev in self.events {
    match ev {
      Tx(step~, bytes~) => {
        lines.push("[step \{step}] >>> TX \{bytes.length()} byte(s)")
        lines.push(format_hex_ascii(bytes))
      }
      Rx(bytes~) => {
        lines.push("<<< RX \{bytes.length()} byte(s)")
        lines.push(format_hex_ascii(bytes))
      }
      HalfClosed(step~) => lines.push("[step \{step}] >>> TX EOF (half-close)")
      QuietElapsed(step~, ms~) =>
        lines.push("[step \{step}] ... quiet \{ms} ms ok")
      Captured(step~, name~, value~) =>
        lines.push("[step \{step}] $= captured \{name} = \"\{value}\"")
      Failed(step~, reason~, detail~) => {
        lines.push("[step \{step}] !!! FAIL: \{reason}")
        if detail is Some(d) {
          lines.push(d)
        }
      }
    }
  }
  lines.join("\n")
}

///|
/// Serialize captured inbound chunks as hex strings inside a JSON capture payload.
pub fn Transcript::to_capture_json(self : Transcript) -> Json {
  let chunks = self.inbound_chunks.map(chunk => Json::string(@hex.encode(chunk)))
  { "case": Json::string(self.case_name), "chunks_hex": Json::array(chunks) }
}

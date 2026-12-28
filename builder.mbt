///|
/// Fluent builder for constructing Sockcase byte-stream cases in MoonBit tests.
struct CaseBuilder {
  name : String
  mut timeout_ms : Int32
  steps : Array[Step]
}

///|
/// Start building a named conversation case with the default 1000 ms timeout.
pub fn CaseBuilder::new(name : String) -> CaseBuilder {
  { name, timeout_ms: 1000, steps: [], }
}

///|
/// Override the per-operation timeout in milliseconds.
pub fn CaseBuilder::timeout_ms(self : CaseBuilder, ms : Int32) -> CaseBuilder {
  self.timeout_ms = ms
  self
}

///|
/// Append a UTF-8 write step.
pub fn CaseBuilder::send_text(self : CaseBuilder, text : String) -> CaseBuilder {
  self.steps.push(Send(payload_from_text(text)))
  self
}

///|
/// Append a raw binary write step.
pub fn CaseBuilder::send_bytes(
  self : CaseBuilder,
  bytes : Bytes,
) -> CaseBuilder {
  self.steps.push(Send(bytes))
  self
}

///|
/// Append a template-interpolated write step (`{{var}}`).
pub fn CaseBuilder::send_template(
  self : CaseBuilder,
  template : String,
  is_hex~ : Bool = false,
) -> CaseBuilder {
  self.steps.push(SendTemplate(template, is_hex~))
  self
}

///|
/// Append a fragmented client write step split into chunks of `chunk_size` bytes.
pub fn CaseBuilder::send_chunked(
  self : CaseBuilder,
  bytes : Bytes,
  chunk_size : Int32,
  delay_ms~ : Int32 = 0,
) -> CaseBuilder {
  self.steps.push(SendChunked(bytes, chunk_size, delay_ms))
  self
}

///|
/// Append a framed JSON write step.
pub fn CaseBuilder::send_json(
  self : CaseBuilder,
  payload : Json,
  framing~ : FrameCodec = Line(strip_cr=true),
) -> CaseBuilder {
  self.steps.push(SendJson(payload, framing~))
  self
}

///|
/// Append a client-side write half-close step (`shutdown(SHUT_WR)` / `socket.end()`).
pub fn CaseBuilder::send_eof(self : CaseBuilder) -> CaseBuilder {
  self.steps.push(SendEof)
  self
}

///|
/// Append an exact UTF-8 byte expectation step.
pub fn CaseBuilder::expect_text(
  self : CaseBuilder,
  text : String,
) -> CaseBuilder {
  self.steps.push(Expect(payload_from_text(text)))
  self
}

///|
/// Append an exact raw binary expectation step.
pub fn CaseBuilder::expect_bytes(
  self : CaseBuilder,
  bytes : Bytes,
) -> CaseBuilder {
  self.steps.push(Expect(bytes))
  self
}

///|
/// Append a delimited read step (`expect_until`) with optional pattern assertion and capture.
pub fn CaseBuilder::expect_until(
  self : CaseBuilder,
  delimiter : Bytes,
  matcher~ : TextMatch? = None,
  save_as~ : String? = None,
  max_bytes~ : Int32 = max_payload_bytes,
) -> CaseBuilder {
  self.steps.push(ExpectUntil(delimiter, matcher~, save_as~, max_bytes~))
  self
}

///|
/// Append a newline-delimited line expectation step (strips optional `\r`).
pub fn CaseBuilder::expect_line(
  self : CaseBuilder,
  matcher~ : TextMatch? = None,
  save_as~ : String? = None,
) -> CaseBuilder {
  self.steps.push(
    ExpectFrame(Line(strip_cr=true), matcher~, hex_exact=None, save_as~),
  )
  self
}

///|
/// Append a framed protocol expectation step (`u16be`/`u32be`/`content_length`/`line`).
pub fn CaseBuilder::expect_frame(
  self : CaseBuilder,
  codec : FrameCodec,
  matcher~ : TextMatch? = None,
  hex_exact~ : Bytes? = None,
  save_as~ : String? = None,
) -> CaseBuilder {
  self.steps.push(ExpectFrame(codec, matcher~, hex_exact~, save_as~))
  self
}

///|
/// Append a framed JSON structural assertion and variable capture step.
pub fn CaseBuilder::expect_json(
  self : CaseBuilder,
  rules : Array[JsonRule],
  captures~ : Array[CaptureSpec] = [],
  codec~ : FrameCodec = Line(strip_cr=true),
) -> CaseBuilder {
  self.steps.push(ExpectJson(codec, rules, captures))
  self
}

///|
/// Append a silence check requiring no peer bytes or EOF for `ms`.
pub fn CaseBuilder::quiet_ms(self : CaseBuilder, ms : Int32) -> CaseBuilder {
  self.steps.push(Quiet(ms))
  self
}

///|
/// Append an orderly end-of-stream check as the final step.
pub fn CaseBuilder::expect_eof(self : CaseBuilder) -> CaseBuilder {
  self.steps.push(ExpectEof)
  self
}

///|
/// Finalize the `Case` specification.
pub fn CaseBuilder::build(self : CaseBuilder) -> Case {
  { name: self.name, timeout_ms: self.timeout_ms, steps: self.steps, }
}

///|
fn payload_from_text(text : String) -> Bytes {
  @utf8.encode(text[:])
}

///|
/// Deterministic in-memory runner outcome for unit-testing protocol state machines
/// without opening OS sockets.
#derive(Eq, Debug)
pub(all) struct MemoryOutcome {
  passed : Bool
  step : Int32
  sent : Array[Bytes]
  message : String?
}

///|
/// Detailed deterministic simulation outcome including wire transcript and captured variables.
pub(all) struct MemoryDetailedOutcome {
  passed : Bool
  step : Int32
  sent : Array[Bytes]
  message : String?
  detail : String?
  vars : Map[String, String]
  transcript : Transcript
}

///|
/// Drive a `Case` state machine deterministically against pre-scripted peer chunks,
/// returning the full transcript, failure hex diff, and captured variables.
pub fn run_memory_detailed(
  spec : Case,
  inbound_chunks : Array[Bytes],
  close_after~ : Bool = true,
  vars~ : Map[String, String] = Map([]),
) -> MemoryDetailedOutcome {
  let session = Session::new_with_vars(spec, vars)
  let sent : Array[Bytes] = []
  let mut chunk_idx = 0
  let mut eof_sent = false
  let mut guard_iters = 0
  while guard_iters < 4096 {
    guard_iters += 1
    match session.next() {
      Pass =>
        return {
          passed: true,
          step: session.step() - 1,
          sent,
          message: None,
          detail: None,
          vars: session.vars(),
          transcript: session.transcript(),
        }
      Fail(msg) =>
        return {
          passed: false,
          step: session.step(),
          sent,
          message: Some(msg),
          detail: session.failure_detail(),
          vars: session.vars(),
          transcript: session.transcript(),
        }
      Write(bytes) => {
        sent.push(bytes)
        session.written()
      }
      HalfClose => session.half_closed()
      Delay(_) | QuietFor(_) => session.timed_out(session.step())
      Await(_) =>
        if chunk_idx < inbound_chunks.length() {
          session.receive(inbound_chunks[chunk_idx])
          chunk_idx += 1
        } else if close_after && !eof_sent {
          eof_sent = true
          session.end()
        } else {
          session.timed_out(session.step())
        }
    }
  }
  {
    passed: false,
    step: session.step(),
    sent,
    message: Some("memory runner iteration limit exceeded"),
    detail: session.failure_detail(),
    vars: session.vars(),
    transcript: session.transcript(),
  }
}

///|
/// Drive a `Case` state machine deterministically against pre-scripted peer chunks.
/// Each incoming chunk in `inbound_chunks` is fed when `Session::next` reaches `Await`;
/// once chunks are exhausted, `close_after` controls whether EOF is delivered.
pub fn run_memory(
  spec : Case,
  inbound_chunks : Array[Bytes],
  close_after~ : Bool = true,
) -> MemoryOutcome {
  let full = run_memory_detailed(spec, inbound_chunks, close_after~)
  {
    passed: full.passed,
    step: full.step,
    sent: full.sent,
    message: full.message,
  }
}

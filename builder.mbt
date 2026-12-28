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
/// Drive a `Case` state machine deterministically against pre-scripted peer chunks.
/// Each incoming chunk in `inbound_chunks` is fed when `Session::next` reaches `Await`;
/// once chunks are exhausted, `close_after` controls whether EOF is delivered.
pub fn run_memory(
  spec : Case,
  inbound_chunks : Array[Bytes],
  close_after~ : Bool = true,
) -> MemoryOutcome {
  let session = Session::new(spec)
  let sent : Array[Bytes] = []
  let mut chunk_idx = 0
  let mut eof_sent = false
  let mut guard_iters = 0
  while guard_iters < 4096 {
    guard_iters += 1
    match session.next() {
      Pass =>
        return { passed: true, step: session.step() - 1, sent, message: None, }
      Fail(msg) =>
        return {
          passed: false,
          step: session.step(),
          sent,
          message: Some(msg),
        }
      Write(bytes) => {
        sent.push(bytes)
        session.written()
      }
      QuietFor(_) =>
        // Pure deterministic simulation advances quiet timers immediately unless
        // unread bytes arrived in `receive`.
        session.timed_out(session.step())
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
  }
}

///|
/// The next action for a transport adapter.
pub(all) enum Action {
  Write(Bytes)
  HalfClose
  Delay(Int32)
  Await(Int32)
  QuietFor(Int32)
  Pass
  Fail(String)
}

///|
/// The state of one conversation. Received bytes can arrive in any chunks.
struct Session {
  spec : Case
  vars : Map[String, String]
  transcript : Transcript
  mut cursor : Int32
  mut matched : Int32
  mut chunk_pause : Bool
  mut inbox : Array[Byte]
  mut offset : Int32
  mut failure : String?
  mut failure_detail : String?
  mut eof : Bool
}

///|
/// Start a conversation using a validated case.
pub fn Session::new(spec : Case) -> Session {
  Session::new_with_vars(spec, Map([]))
}

///|
/// Start a conversation using a validated case and initial template variables.
pub fn Session::new_with_vars(
  spec : Case,
  initial_vars : Map[String, String],
) -> Session {
  let vars : Map[String, String] = Map([])
  for k, v in initial_vars {
    vars[k] = v
  }
  {
    spec,
    vars,
    transcript: Transcript::new(spec.name),
    cursor: 0,
    matched: 0,
    chunk_pause: false,
    inbox: [],
    offset: 0,
    failure: None,
    failure_detail: None,
    eof: false,
  }
}

///|
/// Return the wire transcript recorded so far.
pub fn Session::transcript(self : Session) -> Transcript {
  self.transcript
}

///|
/// Return the current captured variables map.
pub fn Session::vars(self : Session) -> Map[String, String] {
  self.vars
}

///|
/// Return optional expanded diagnostic detail (such as a wire hex-ASCII diff).
pub fn Session::failure_detail(self : Session) -> String? {
  self.failure_detail
}

///|
/// Mark the peer's end of stream. Pending expectations are checked by `next`.
pub fn Session::end(self : Session) -> Unit {
  self.eof = true
}

///|
/// The current operation number, starting at one.
pub fn Session::step(self : Session) -> Int32 {
  self.cursor + 1
}

///|
fn Session::fail_with(
  self : Session,
  message : String,
  detail~ : String? = None,
) -> Action {
  self.failure = Some(message)
  self.failure_detail = detail
  self.transcript.record_failure(self.step(), message, detail)
  Fail(message)
}

///|
/// Add a chunk from the peer. The receive buffer has a fixed limit.
pub fn Session::receive(self : Session, chunk : Bytes) -> Unit {
  if self.failure is Some(_) {
    return
  }
  self.transcript.record_rx(chunk)
  let unread = self.inbox.length() - self.offset
  if chunk.length() > max_payload_bytes - unread {
    let msg = "receive buffer exceeds \{max_payload_bytes} bytes"
    self.failure = Some(msg)
    self.transcript.record_failure(self.step(), msg, None)
    return
  }
  if self.offset > 0 {
    let pending : Array[Byte] = []
    for i in self.offset..<self.inbox.length() {
      pending.push(self.inbox[i])
    }
    self.inbox = pending
    self.offset = 0
  }
  for byte in chunk {
    self.inbox.push(byte)
  }
}

///|
fn slice_bytes_range(bytes : Bytes, start : Int32, end : Int32) -> Bytes {
  let out : Array[Byte] = []
  for i in start..<end {
    out.push(bytes[i])
  }
  Bytes::from_array(out)
}

///|
/// Confirm that the transport has completed the write requested by `next`.
pub fn Session::written(self : Session) -> Unit {
  match self.spec.steps.get(self.cursor) {
    Some(Send(bytes)) => {
      self.transcript.record_tx(self.step(), bytes)
      self.cursor += 1
    }
    Some(SendTemplate(raw, is_hex~)) => {
      match self.resolve_template_bytes(raw, is_hex) {
        Ok(bytes) => self.transcript.record_tx(self.step(), bytes)
        Err(_) => ()
      }
      self.cursor += 1
    }
    Some(SendJson(payload, framing~)) => {
      match self.resolve_json_bytes(payload, framing) {
        Ok(bytes) => self.transcript.record_tx(self.step(), bytes)
        Err(_) => ()
      }
      self.cursor += 1
    }
    Some(SendChunked(bytes, chunk_size, delay_ms)) => {
      let end = if self.matched + chunk_size < bytes.length() {
        self.matched + chunk_size
      } else {
        bytes.length()
      }
      self.transcript.record_tx(
        self.step(),
        slice_bytes_range(bytes, self.matched, end),
      )
      self.matched = end
      if self.matched >= bytes.length() {
        self.matched = 0
        self.chunk_pause = false
        self.cursor += 1
      } else if delay_ms > 0 {
        self.chunk_pause = true
      }
    }
    _ => ()
  }
}

///|
/// Confirm that the transport has sent client-side EOF (`socket.end()`).
pub fn Session::half_closed(self : Session) -> Unit {
  if self.spec.steps.get(self.cursor) is Some(SendEof) {
    self.transcript.record_half_close(self.step())
    self.cursor += 1
  }
}

///|
fn Session::resolve_template_bytes(
  self : Session,
  raw : String,
  is_hex : Bool,
) -> Result[Bytes, String] {
  let rendered = match interpolate_template(raw, self.vars) {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  let bytes = if is_hex {
    @hex.decode(rendered) catch {
      _ =>
        return Err(
          "template produced invalid hexadecimal payload: '\{rendered}'",
        )
    }
  } else {
    @utf8.encode(rendered[:])
  }
  if bytes.length() > max_payload_bytes {
    Err("rendered payload exceeds \{max_payload_bytes} bytes")
  } else {
    Ok(bytes)
  }
}

///|
fn Session::resolve_json_bytes(
  self : Session,
  payload : Json,
  framing : FrameCodec,
) -> Result[Bytes, String] {
  let rendered = match interpolate_json(payload, self.vars) {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let raw_bytes = @utf8.encode(rendered.stringify()[:])
  let framed = encode_frame(raw_bytes, framing)
  if framed.length() > max_payload_bytes {
    Err("encoded JSON frame exceeds \{max_payload_bytes} bytes")
  } else {
    Ok(framed)
  }
}

///|
/// Apply a deadline for the supplied operation. Timers for earlier operations are ignored.
pub fn Session::timed_out(self : Session, step : Int32) -> Unit {
  guard step == self.step() && self.failure is None else { return }
  match self.spec.steps.get(self.cursor) {
    Some(Quiet(ms)) if self.offset == self.inbox.length() && !self.eof => {
      self.transcript.record_quiet(step, ms)
      self.cursor += 1
    }
    Some(SendChunked(_, _, _)) if self.chunk_pause => self.chunk_pause = false
    Some(
      Send(_)
      | SendTemplate(_, ..)
      | SendChunked(_, _, _)
      | SendJson(_, ..)
      | SendEof,
    ) => ignore(self.fail_with("timed out writing request"))
    Some(Expect(bytes)) =>
      ignore(
        self.fail_with(
          "timed out after \{self.matched} of \{bytes.length()} expected bytes",
        ),
      )
    Some(ExpectUntil(_, ..)) =>
      ignore(self.fail_with("timed out waiting for delimiter"))
    Some(ExpectFrame(_, ..)) | Some(ExpectJson(_, _, _)) =>
      ignore(self.fail_with("timed out waiting for complete frame"))
    Some(ExpectEof) => ignore(self.fail_with("timed out waiting for EOF"))
    Some(Quiet(_)) =>
      ignore(self.fail_with("peer was not quiet for the entire interval"))
    None => ()
  }
}

///|
fn build_actual_mismatch_bytes(
  wanted : Bytes,
  matched : Int32,
  inbox : Array[Byte],
  offset : Int32,
) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<matched {
    out.push(wanted[i])
  }
  for i in offset..<inbox.length() {
    out.push(inbox[i])
  }
  Bytes::from_array(out)
}

///|
/// Consume available replies and return the next transport action.
pub fn Session::next(self : Session) -> Action {
  if self.failure is Some(message) {
    return Fail(message)
  }
  while self.cursor < self.spec.steps.length() {
    match self.spec.steps[self.cursor] {
      Send(_)
      | SendTemplate(_, ..)
      | SendChunked(_, _, _)
      | SendJson(_, ..)
      | SendEof if self.eof =>
        return self.fail_with("peer closed before the next write")
      Send(payload) => return Write(payload)
      SendEof => return HalfClose
      SendTemplate(raw, is_hex~) =>
        match self.resolve_template_bytes(raw, is_hex) {
          Ok(bytes) => return Write(bytes)
          Err(msg) => return self.fail_with(msg)
        }
      SendJson(payload, framing~) =>
        match self.resolve_json_bytes(payload, framing) {
          Ok(bytes) => return Write(bytes)
          Err(msg) => return self.fail_with(msg)
        }
      SendChunked(bytes, chunk_size, delay_ms) =>
        if self.chunk_pause {
          return Delay(delay_ms)
        } else {
          let end = if self.matched + chunk_size < bytes.length() {
            self.matched + chunk_size
          } else {
            bytes.length()
          }
          return Write(slice_bytes_range(bytes, self.matched, end))
        }
      Quiet(ms) => {
        if self.offset < self.inbox.length() {
          return self.fail_with("received bytes during a quiet interval")
        }
        if self.eof {
          return self.fail_with("peer closed during a quiet interval")
        }
        return QuietFor(ms)
      }
      ExpectEof => {
        if self.offset < self.inbox.length() {
          return self.fail_with("received bytes while waiting for EOF")
        }
        if !self.eof {
          return Await(self.spec.timeout_ms)
        }
        self.cursor += 1
      }
      Expect(wanted) => {
        while self.matched < wanted.length() &&
              self.offset < self.inbox.length() {
          let actual = self.inbox[self.offset]
          let expected = wanted[self.matched]
          if actual != expected {
            let at = self.matched + 1
            let got = actual.to_int().to_string(radix=16)
            let need = expected.to_int().to_string(radix=16)
            let message = "byte \{at}: expected 0x\{need}, received 0x\{got}"
            let actual_bytes = build_actual_mismatch_bytes(
              wanted,
              self.matched,
              self.inbox,
              self.offset,
            )
            let diff = format_byte_diff(wanted, actual_bytes, self.matched)
            return self.fail_with(message, detail=Some(diff))
          }
          self.matched += 1
          self.offset += 1
        }
        if self.matched < wanted.length() {
          if self.eof {
            return self.fail_with(
              "peer closed after \{self.matched} of \{wanted.length()} expected bytes",
            )
          }
          return Await(self.spec.timeout_ms)
        }
        self.matched = 0
        self.cursor += 1
      }
      ExpectUntil(delimiter, matcher~, save_as~, max_bytes~) =>
        match find_subbytes(self.inbox, self.offset, delimiter) {
          None => {
            let unread = self.inbox.length() - self.offset
            if unread > max_bytes {
              return self.fail_with(
                "buffered \{unread} bytes exceeding max_bytes=\{max_bytes} before delimiter",
              )
            }
            if self.eof {
              return self.fail_with("peer closed before delimiter")
            }
            return Await(self.spec.timeout_ms)
          }
          Some(delim_pos) => {
            let payload_len = delim_pos - self.offset
            if payload_len > max_bytes {
              return self.fail_with(
                "delimited payload \{payload_len} bytes exceeds max_bytes=\{max_bytes}",
              )
            }
            let payload = slice_array_bytes(self.inbox, self.offset, delim_pos)
            self.offset = delim_pos + delimiter.length()
            if matcher is Some(pred) {
              let text = @utf8.decode(payload[:]) catch {
                _ =>
                  return self.fail_with("delimited payload is not valid UTF-8")
              }
              match match_text(text, pred, self.vars) {
                Ok(_) => ()
                Err(msg) => return self.fail_with(msg)
              }
              if save_as is Some(var_name) {
                self.vars[var_name] = text
                self.transcript.record_capture(self.step(), var_name, text)
              }
            } else if save_as is Some(var_name) {
              let val = @utf8.decode(payload[:]) catch {
                _ => @hex.encode(payload)
              }
              self.vars[var_name] = val
              self.transcript.record_capture(self.step(), var_name, val)
            }
            self.cursor += 1
          }
        }
      ExpectFrame(codec, matcher~, hex_exact~, save_as~) =>
        match
          try_decode_frame(self.inbox, self.offset, codec, max_payload_bytes) {
          Err(msg) => return self.fail_with(msg)
          Ok(None) =>
            if self.eof {
              return self.fail_with("peer closed before complete frame")
            } else {
              return Await(self.spec.timeout_ms)
            }
          Ok(Some((payload, consumed))) => {
            self.offset += consumed
            if hex_exact is Some(want) {
              let limit = if want.length() < payload.length() {
                want.length()
              } else {
                payload.length()
              }
              for i in 0..<limit {
                if payload[i] != want[i] {
                  let at = i + 1
                  let got = payload[i].to_int().to_string(radix=16)
                  let need = want[i].to_int().to_string(radix=16)
                  let message = "frame byte \{at}: expected 0x\{need}, received 0x\{got}"
                  let diff = format_byte_diff(want, payload, i)
                  return self.fail_with(message, detail=Some(diff))
                }
              }
              if payload.length() != want.length() {
                let diff = format_byte_diff(want, payload, limit)
                return self.fail_with(
                  "frame length mismatch: expected \{want.length()} bytes, received \{payload.length()} bytes",
                  detail=Some(diff),
                )
              }
            }
            if matcher is Some(pred) {
              let text = @utf8.decode(payload[:]) catch {
                _ => return self.fail_with("frame payload is not valid UTF-8")
              }
              match match_text(text, pred, self.vars) {
                Ok(_) => ()
                Err(msg) => return self.fail_with(msg)
              }
              if save_as is Some(var_name) {
                self.vars[var_name] = text
                self.transcript.record_capture(self.step(), var_name, text)
              }
            } else if save_as is Some(var_name) {
              let val = if hex_exact is Some(_) {
                @hex.encode(payload)
              } else {
                @utf8.decode(payload[:]) catch {
                  _ => @hex.encode(payload)
                }
              }
              self.vars[var_name] = val
              self.transcript.record_capture(self.step(), var_name, val)
            }
            self.cursor += 1
          }
        }
      ExpectJson(codec, rules, captures) =>
        match
          try_decode_frame(self.inbox, self.offset, codec, max_payload_bytes) {
          Err(msg) => return self.fail_with(msg)
          Ok(None) =>
            if self.eof {
              return self.fail_with("peer closed before complete JSON frame")
            } else {
              return Await(self.spec.timeout_ms)
            }
          Ok(Some((payload, consumed))) => {
            self.offset += consumed
            match verify_json_rules(payload, rules, captures, self.vars) {
              Err(msg) => return self.fail_with(msg)
              Ok(pairs) =>
                for pair in pairs {
                  let (k, v) = pair
                  self.vars[k] = v
                  self.transcript.record_capture(self.step(), k, v)
                }
            }
            self.cursor += 1
          }
        }
    }
  }
  let extra = self.inbox.length() - self.offset
  if extra > 0 {
    self.fail_with("received \{extra} unexpected trailing bytes")
  } else {
    Pass
  }
}

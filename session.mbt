///|
/// The next action for a transport adapter.
pub(all) enum Action {
  Write(Bytes)
  Await(Int32)
  Pass
  Fail(String)
}

///|
/// The state of one conversation. Received bytes can arrive in any chunks.
struct Session {
  spec : Case
  mut cursor : Int32
  mut matched : Int32
  mut inbox : Array[Byte]
  mut offset : Int32
  mut failure : String?
  mut eof : Bool
}

///|
/// Start a conversation using a validated case.
pub fn Session::new(spec : Case) -> Session {
  {
    spec,
    cursor: 0,
    matched: 0,
    inbox: [],
    offset: 0,
    failure: None,
    eof: false,
  }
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
/// Add a chunk from the peer. The receive buffer has a fixed limit.
pub fn Session::receive(self : Session, chunk : Bytes) -> Unit {
  if self.failure is Some(_) {
    return
  }
  let unread = self.inbox.length() - self.offset
  if chunk.length() > max_payload_bytes - unread {
    self.failure = Some("receive buffer exceeds \{max_payload_bytes} bytes")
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
/// Confirm that the transport has completed the write requested by `next`.
pub fn Session::written(self : Session) -> Unit {
  if self.spec.steps.get(self.cursor) is Some(Send(_)) {
    self.cursor += 1
  }
}

///|
/// Consume available replies and return the next transport action.
pub fn Session::next(self : Session) -> Action {
  if self.failure is Some(message) {
    return Fail(message)
  }
  while self.cursor < self.spec.steps.length() {
    match self.spec.steps[self.cursor] {
      Send(_) if self.eof => return Fail("peer closed before the next write")
      Send(payload) => return Write(payload)
      ExpectEof => {
        if self.offset < self.inbox.length() {
          return Fail("received bytes while waiting for EOF")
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
            self.failure = Some(message)
            return Fail(message)
          }
          self.matched += 1
          self.offset += 1
        }
        if self.matched < wanted.length() {
          if self.eof {
            return Fail(
              "peer closed after \{self.matched} of \{wanted.length()} expected bytes",
            )
          }
          return Await(self.spec.timeout_ms)
        }
        self.matched = 0
        self.cursor += 1
      }
    }
  }
  let extra = self.inbox.length() - self.offset
  if extra > 0 {
    Fail("received \{extra} unexpected trailing bytes")
  } else {
    Pass
  }
}

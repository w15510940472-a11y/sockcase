///|
fn session(steps : Array[@sockcase.Step]) -> @sockcase.Session {
  @sockcase.Session::new({ name: "test", timeout_ms: 200, steps, })
}

///|
test "a response can span chunks and a chunk can span expectations" {
  let run = session([Send(b"ping"), Expect(b"pong"), Expect(b"!")])
  guard run.next() is Write(payload) else { fail("expected a write") }
  assert_eq(payload, b"ping")
  run.written()
  run.receive(b"po")
  guard run.next() is Await(200) else { fail("expected to wait") }
  run.receive(b"ng!")
  guard run.next() is Pass else { fail("expected both responses to match") }
}

///|
test "byte mismatches report the offset across chunks" {
  let run = session([Expect(b"OK")])
  run.receive(b"O")
  ignore(run.next())
  run.receive(b"Y")
  guard run.next() is Fail(message) else { fail("expected mismatch") }
  inspect(message, content="byte 2: expected 0x4b, received 0x59")
}

///|
test "buffered trailing bytes fail the case" {
  let run = session([Expect(b"OK")])
  run.receive(b"OK!")
  guard run.next() is Fail(message) else {
    fail("expected trailing byte failure")
  }
  inspect(message, content="received 1 unexpected trailing bytes")
}

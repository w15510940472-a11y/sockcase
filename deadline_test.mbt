///|
test "silence passes only when its own timer elapses" {
  let run = session([Quiet(25), Expect(b"ready")])
  guard run.next() is QuietFor(25) else { fail("expected quiet interval") }
  run.timed_out(2)
  guard run.next() is QuietFor(25) else { fail("ignored unrelated timer") }
  run.timed_out(1)
  run.receive(b"ready")
  guard run.next() is Pass else { fail("expected silence and ready message") }
}

///|
test "unsolicited bytes fail a quiet interval" {
  let run = session([Expect(b"ok"), Quiet(25)])
  run.receive(b"okx")
  guard run.next() is Fail(message) else { fail("expected unexpected traffic") }
  inspect(message, content="received bytes during a quiet interval")
}

///|
test "a partial reply keeps its original operation deadline" {
  let run = session([Expect(b"okay")])
  guard run.next() is Await(200) else { fail("expected deadline") }
  run.receive(b"ok")
  guard run.next() is Await(200) else { fail("expected incomplete reply") }
  assert_eq(run.step(), 1)
  run.timed_out(1)
  guard run.next() is Fail(message) else { fail("expected timeout") }
  inspect(message, content="timed out after 2 of 4 expected bytes")
}

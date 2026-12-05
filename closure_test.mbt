///|
test "EOF after a full reply passes, but an early EOF reports the short reply" {
  let ready = session([Expect(b"OK"), ExpectEof])
  ready.receive(b"OK")
  guard ready.next() is Await(200) else { fail("expected to wait for EOF") }
  ready.end()
  guard ready.next() is Pass else { fail("expected complete reply and EOF") }

  let short = session([Expect(b"OK"), ExpectEof])
  short.receive(b"O")
  short.end()
  guard short.next() is Fail(message) else { fail("expected premature EOF") }
  inspect(message, content="peer closed after 1 of 2 expected bytes")
}

///|
test "EOF may appear only at the end of a case" {
  let source =
    #|{"version":1,"cases":[{"name":"closed","steps":[{"expect_eof":true},{"expect_text":"OK"}]}]}
  inspect(
    bad_manifest(source),
    content="$.cases[0].steps[0]: expect_eof must be the last operation",
  )
}

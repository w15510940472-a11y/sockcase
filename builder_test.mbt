///|
test "CaseBuilder and run_memory verify split replies and byte mismatches cleanly" {
  let spec = @sockcase.CaseBuilder::new("split-health")
    .timeout_ms(500)
    .send_text("HEALTH\n")
    .expect_text("ready\n")
    .expect_eof()
    .build()

  let ok = @sockcase.run_memory(spec, [b"re", b"ady\n"])
  assert_eq(ok.passed, true)
  assert_eq(ok.step, 3)
  assert_eq(ok.sent, [b"HEALTH\n"])
  assert_eq(ok.message, None)

  let mismatch = @sockcase.CaseBuilder::new("binary-frame")
    .send_bytes(b"\x01\x02")
    .expect_bytes(b"\x01\x03")
    .build()
  let bad = @sockcase.run_memory(mismatch, [b"\x01\x09"])
  assert_eq(bad.passed, false)
  assert_eq(bad.step, 2)
  assert_eq(bad.message, Some("byte 2: expected 0x3, received 0x9"))
}

///|
test "format_hex_ascii renders canonical 16-byte rows and handles empty input" {
  assert_eq(@sockcase.format_hex_ascii(b""), "<empty>")
  let sample = b"PING\x00\x7f\xffOK!"
  let rendered = @sockcase.format_hex_ascii(sample)
  assert_true(rendered.contains("0000: 50 49 4e 47 00 7f ff 4f 4b 21"))
  assert_true(rendered.contains("|PING...OK!|"))
}

///|
test "format_byte_diff pinpoints mismatch offset across expected and actual frames" {
  let expected = b"\x01\x02HELLO\x03"
  let actual = b"\x01\x02HEXLO\x03"
  let report = @sockcase.format_byte_diff(expected, actual, 4)
  assert_true(report.contains("diff near byte 5 (showing from offset 0):"))
  assert_true(report.contains("48 45 4c 4c 4f"))
  assert_true(report.contains("48 45 58 4c 4f"))
}

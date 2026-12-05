///|
test "hex payloads preserve NUL and bytes above 0x7f" {
  let source =
    #|{"version":1,"cases":[{"name":"binary","steps":[{"send_hex":"00807fFF"},{"expect_hex":"7f80"}]}]}
  let suite = @sockcase.parse_suite(source)
  guard suite.cases[0].steps[0] is Send(bytes) else { fail("expected Send") }
  assert_eq(bytes, b"\x00\x80\x7f\xff")
}

///|
test "odd length hexadecimal payloads fail before connecting" {
  let source =
    #|{"version":1,"cases":[{"name":"binary","steps":[{"send_hex":"fff"}]}]}
  inspect(
    bad_manifest(source),
    content="$.cases[0].steps[0].send_hex: expected an even number of hexadecimal digits",
  )
}

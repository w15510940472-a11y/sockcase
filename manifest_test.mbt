///|
test "decode named conversations and UTF-8 requests" {
  let suite = @sockcase.parse_suite(
    (
      #|{"version":1,"cases":[{"name":"local health","steps":[{"send_text":"健康\n"},{"expect_text":"OK\n"}]}]}
    ),
  )
  let spec = suite.cases[0]
  inspect(spec.name, content="local health")
  inspect(spec.timeout_ms, content="1000")
  guard spec.steps[0] is Send(bytes) else { fail("expected Send") }
  assert_eq(bytes.length(), 7)
}

///|
fn bad_manifest(source : StringView) -> String raise {
  try {
    ignore(@sockcase.parse_suite(source))
    fail("expected invalid suite")
  } catch {
    @sockcase.Invalid(..) as e => e.message()
    e => raise e
  }
}

///|
test "point to a misspelled operation" {
  let source =
    #|{"version":1,"cases":[{"name":"ready","steps":[{"expect_txt":"ready"}]}]}
  inspect(
    bad_manifest(source),
    content="$.cases[0].steps[0].expect_txt: unknown operation",
  )
}

///|
test "reject duplicate JSON keys" {
  let source =
    #|{"version":1,"version":1,"cases":[]}
  assert_true(bad_manifest(source).has_prefix("$: invalid JSON"))
}

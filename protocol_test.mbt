///|
test "template interpolation handles variables and diagnostics" {
  let vars : Map[String, String] = Map([("id", "42"), ("tok", "abc-9")])
  assert_eq(
    @sockcase.interpolate_template("AUTH {{tok}} #{{id}}", vars),
    Ok("AUTH abc-9 #42"),
  )
  guard @sockcase.interpolate_template("AUTH {{missing}}", vars) is Err(msg) else {
    fail("expected missing var error")
  }
  assert_true(msg.contains("undefined template variable 'missing'"))
  guard @sockcase.interpolate_template("{{unclosed", vars) is Err(uerr) else {
    fail("expected unclosed placeholder error")
  }
  assert_true(uerr.contains("unclosed template placeholder"))
}

///|
test "glob and text matchers evaluate patterns cleanly" {
  let vars : Map[String, String] = Map([("ver", "2")])
  assert_true(@sockcase.glob_match("READY v* pid=?", "READY v2.1 pid=7"))
  assert_false(@sockcase.glob_match("READY v* pid=?", "READY v2.1 pid=77"))
  assert_eq(
    @sockcase.match_text("server-v2-ready", Glob("*-v{{ver}}-*"), vars),
    Ok(()),
  )
  guard @sockcase.match_text("nope", Prefix("READY"), vars) is Err(msg) else {
    fail("expected prefix mismatch")
  }
  assert_true(msg.contains("expected prefix"))
}

///|
test "incremental frame decoder handles all codecs byte by byte" {
  let codecs : Array[@sockcase.FrameCodec] = [
    Line(strip_cr=true),
    ContentLength,
    U16BE,
    U16LE,
    U32BE,
    U32LE,
  ]
  for codec in codecs {
    let payload = b"{\"ok\":true}"
    let wire = @sockcase.encode_frame(payload, codec)
    let buf : Array[Byte] = []
    let mut decoded : (Bytes, Int32)? = None
    for i in 0..<wire.length() {
      buf.push(wire[i])
      match @sockcase.try_decode_frame(buf, 0, codec, 4096) {
        Err(e) => fail("unexpected decode error: \{e}")
        Ok(Some(res)) => decoded = Some(res)
        Ok(None) => ()
      }
    }
    guard decoded is Some((got_payload, consumed)) else {
      fail("frame did not decode")
    }
    assert_eq(got_payload, payload)
    assert_eq(consumed, wire.length())
  }
}

///|
test "content length decoder tolerates extra headers and rejects invalid ones" {
  let msg = b"Content-Type: application/json\r\nContent-Length: 5\r\n\r\nhello!"
  let buf : Array[Byte] = []
  for b in msg {
    buf.push(b)
  }
  guard @sockcase.try_decode_frame(buf, 0, ContentLength, 1024)
    is Ok(Some((payload, consumed))) else {
    fail("expected Content-Length decode")
  }
  assert_eq(payload, b"hello")
  assert_eq(consumed, msg.length() - 1)

  let bad = b"X-Other: 1\r\n\r\nhi"
  let bad_buf : Array[Byte] = []
  for b in bad {
    bad_buf.push(b)
  }
  guard @sockcase.try_decode_frame(bad_buf, 0, ContentLength, 1024) is Err(err) else {
    fail("expected missing Content-Length error")
  }
  assert_true(err.contains("missing Content-Length"))
}

///|
test "json path queries, rules, and variable captures" {
  let payload = @utf8.encode(
    (
      #|{"ok":true,"session":"sess_77","items":[{"name":"alpha","tags":["ipc","v1"]}]}
    )[:],
  )
  let rules : Array[@sockcase.JsonRule] = [
    { path: "$.ok", op: Eq(Json::boolean(true)), },
    { path: "$.session", op: TypeOf("string"), },
    { path: "$.items", op: MinLen(1), },
    { path: "$.items[0].name", op: Contains("alp"), },
    { path: "$.items[0].tags[1]", op: Exists, },
  ]
  let captures : Array[@sockcase.CaptureSpec] = [
    { path: "$.session", var_name: "sid", },
    { path: "$.items[0].name", var_name: "first", },
  ]
  guard @sockcase.verify_json_rules(payload, rules, captures, Map([]))
    is Ok(pairs) else {
    fail("expected json rules and captures to succeed")
  }
  assert_eq(pairs, [("sid", "sess_77"), ("first", "alpha")])
}

///|
test "memory simulation captures JSON token and drives template, chunked write, half-close, and U32BE frame" {
  let req_json : Json = { "op": Json::string("hello"), "id": Json::number(1.0) }
  let spec = @sockcase.CaseBuilder::new("framed rpc")
    .send_json(req_json, framing=ContentLength)
    .expect_json(
      [{ path: "$.ok", op: Eq(Json::boolean(true)), }],
      captures=[{ path: "$.token", var_name: "tok", }],
      codec=ContentLength,
    )
    .send_template("AUTH {{tok}}\n")
    .expect_line(matcher=Some(Glob("READY token={{tok}}")))
    .send_chunked(b"PING", 2, delay_ms=5)
    .send_eof()
    .expect_frame(U32BE, hex_exact=Some(b"PONG"))
    .expect_eof()
    .build()

  let r1 = @sockcase.encode_frame(
    @utf8.encode("{\"ok\":true,\"token\":\"xyz99\"}"[:]),
    ContentLength,
  )
  let r2 = b"READY token=xyz99\r\n"
  let r3 = @sockcase.encode_frame(b"PONG", U32BE)
  let out = @sockcase.run_memory_detailed(spec, [r1, r2, r3])
  assert_eq(out.passed, true)
  assert_eq(out.vars.get("tok"), Some("xyz99"))
  assert_true(out.transcript.format_trace().contains("captured tok"))
  assert_true(out.transcript.format_trace().contains("half-close"))
}

///|
test "manifest bundle parses vars, defaults, tags, and new step operations" {
  let src =
    #|{
    #|  "version": 1,
    #|  "vars": { "env": "local" },
    #|  "defaults": { "timeout_ms": 400, "tags": ["smoke"] },
    #|  "cases": [
    #|    {
    #|      "name": "rpc-flow",
    #|      "tags": ["rpc"],
    #|      "description": "Content-Length JSON handshake",
    #|      "steps": [
    #|        { "send_json": { "payload": { "hello": "{{env}}" }, "framing": "content_length" } },
    #|        { "expect_json": { "framing": "content_length", "rules": { "$.ok": true }, "capture": { "sid": "$.sid" } } },
    #|        { "send_template": "WHOAMI {{sid}}\n" },
    #|        { "expect_line": { "prefix": "user:", "save_as": "user_line" } },
    #|        { "send_eof": true },
    #|        { "expect_eof": true }
    #|      ]
    #|    }
    #|  ]
    #|}
  let bundle = @sockcase.parse_suite_bundle(src)
  assert_eq(bundle.vars.get("env"), Some("local"))
  assert_eq(bundle.suite.cases[0].timeout_ms, 400)
  assert_eq(bundle.tags.get("rpc-flow"), Some(["smoke", "rpc"]))
  assert_eq(
    bundle.descriptions.get("rpc-flow"),
    Some("Content-Length JSON handshake"),
  )

  let invalid_after_eof =
    #|{"version":1,"cases":[{"name":"bad","steps":[{"send_eof":true},{"send_text":"hi"}]}]}
  let invalid_res = Ok(@sockcase.parse_suite_bundle(invalid_after_eof)) catch {
    e => Err(e)
  }
  guard invalid_res is Err(e) else {
    fail("expected send after send_eof error")
  }
  assert_true(e.message().contains("cannot write after send_eof"))
}

///|
test "replay suite verifies captured traffic and formats HTML, JUnit, and wire diff reports" {
  let suite_src =
    #|{
    #|  "version": 1,
    #|  "cases": [
    #|    { "name": "echo", "tags": ["fast"], "steps": [ { "send_text": "HI\n" }, { "expect_line": "HI" }, { "expect_eof": true } ] },
    #|    { "name": "bad", "tags": ["slow"], "steps": [ { "expect_text": "ABCD" } ] }
    #|  ]
    #|}
  let bundle = @sockcase.parse_suite_bundle(suite_src)
  let cap_json =
    #|{
    #|  "version": 1,
    #|  "captures": [
    #|    { "case": "echo", "chunks_hex": ["48490a"] },
    #|    { "case": "bad", "chunks_hex": ["41425844"] }
    #|  ]
    #|}
  let caps = @sockcase.parse_capture_bundle(cap_json)
  guard @sockcase.replay_suite(bundle, caps) is Ok(reports) else {
    fail("expected replay result")
  }
  assert_eq(reports.length(), 2)
  assert_eq(reports[0].failure, None)
  assert_true(reports[1].failure is Some(_))
  assert_true(reports[1].detail.unwrap_or("").contains("diff near byte 3"))

  let html = @sockcase.format_html_report(reports)
  assert_true(html.contains("<html"))
  assert_true(html.contains("PASS"))
  assert_true(html.contains("FAIL"))

  let junit = @sockcase.format_junit_report(reports)
  assert_true(junit.contains("tests=\"2\" failures=\"1\""))

  let trace = @sockcase.format_trace_report(reports)
  assert_true(trace.contains(">>> TX 3 byte(s)"))
  assert_true(trace.contains("diff near byte 3"))
}

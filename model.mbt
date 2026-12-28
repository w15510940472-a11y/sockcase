///|
/// Wire framing codecs supported by `send_json`, `expect_frame`, and `expect_json`.
#derive(Eq, Debug)
pub(all) enum FrameCodec {
  Line(strip_cr~ : Bool)
  ContentLength
  U16BE
  U16LE
  U32BE
  U32LE
}

///|
/// Text pattern predicates for framed or delimited daemon replies.
#derive(Eq, Debug)
pub(all) enum TextMatch {
  Exact(String)
  Prefix(String)
  Suffix(String)
  Contains(String)
  Glob(String)
}

///|
/// Assertion operators evaluated against a JSON path (`$.field[0]`).
#derive(Eq, Debug)
pub(all) enum JsonOp {
  Eq(Json)
  Contains(String)
  Exists
  TypeOf(String)
  MinLen(Int32)
}

///|
/// One structural assertion inside `expect_json`.
#derive(Eq, Debug)
pub(all) struct JsonRule {
  path : String
  op : JsonOp
}

///|
/// Capture specification extracting a JSON field into a session variable.
#derive(Eq, Debug)
pub(all) struct CaptureSpec {
  path : String
  var_name : String
}

///|
/// A validated versioned local IPC test suite.
pub(all) struct Suite {
  cases : Array[Case]
}

///|
/// Extended manifest bundle including suite-level variables, case tags, and descriptions.
pub(all) struct SuiteBundle {
  suite : Suite
  vars : Map[String, String]
  tags : Map[String, Array[String]]
  descriptions : Map[String, String]
}

///|
/// One independent conversation on a fresh connection.
pub(all) struct Case {
  name : String
  timeout_ms : Int32
  steps : Array[Step]
}

///|
/// Actions a conversation can take on a byte stream.
pub(all) enum Step {
  Send(Bytes)
  SendTemplate(String, is_hex~ : Bool)
  SendChunked(Bytes, Int32, Int32)
  SendJson(Json, framing~ : FrameCodec)
  SendEof
  Expect(Bytes)
  ExpectUntil(
    Bytes,
    matcher~ : TextMatch?,
    save_as~ : String?,
    max_bytes~ : Int32,
  )
  ExpectFrame(
    FrameCodec,
    matcher~ : TextMatch?,
    hex_exact~ : Bytes?,
    save_as~ : String?,
  )
  ExpectJson(FrameCodec, Array[JsonRule], Array[CaptureSpec])
  ExpectEof
  Quiet(Int32)
}

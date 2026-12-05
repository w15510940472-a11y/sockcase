///|
/// A validated versioned local IPC test suite.
pub(all) struct Suite {
  cases : Array[Case]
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
  Expect(Bytes)
  ExpectEof
  Quiet(Int32)
}

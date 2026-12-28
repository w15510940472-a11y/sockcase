///|
/// A recorded inbound wire capture for one named test case.
pub(all) struct CaseCapture {
  case_name : String
  chunks : Array[Bytes]
  close_after : Bool
}

///|
fn parse_one_capture(
  value : Json,
  path : String,
) -> CaseCapture raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(fields, ["case", "chunks_hex", "close_after"], path)
  let case_name = text_value(required(fields, "case", path), "\{path}.case")
  let chunks_arr = match required(fields, "chunks_hex", path) {
    Array(items) => items
    _ => raise Invalid(path="\{path}.chunks_hex", detail="expected an array")
  }
  let chunks : Array[Bytes] = []
  for idx, entry in chunks_arr {
    let hex_str = any_string(entry, "\{path}.chunks_hex[\{idx}]")
    let decoded = @hex.decode(hex_str) catch {
      _ =>
        raise Invalid(
          path="\{path}.chunks_hex[\{idx}]",
          detail="invalid hexadecimal chunk",
        )
    }
    chunks.push(decoded)
  }
  let close_after = match fields.get("close_after") {
    None => true
    Some(True) => true
    Some(False) => false
    Some(_) =>
      raise Invalid(path="\{path}.close_after", detail="expected a boolean")
  }
  { case_name, chunks, close_after, }
}

///|
/// Parse either a single case capture object or `{ "version": 1, "captures": [...] }`.
pub fn parse_capture_bundle(
  source : StringView,
) -> Array[CaseCapture] raise ManifestError {
  let value = @json.parse(source, reject_duplicate_keys=true) catch {
    err => raise Invalid(path="$", detail="invalid JSON: \{err}")
  }
  let fields = object_fields(value, "$")
  if fields.contains("captures") {
    only_fields(fields, ["version", "captures"], "$")
    if fields.get("version") is Some(v) {
      ignore(integer(v, 1, 1, "$.version"))
    }
    let items = match required(fields, "captures", "$") {
      Array(arr) => arr
      _ => raise Invalid(path="$.captures", detail="expected an array")
    }
    let out : Array[CaseCapture] = []
    for idx, item in items {
      out.push(parse_one_capture(item, "$.captures[\{idx}]"))
    }
    out
  } else {
    [parse_one_capture(value, "$")]
  }
}

///|
/// Filter suite cases by `--filter` glob/substring pattern and/or `--tag`.
pub fn select_cases(
  bundle : SuiteBundle,
  filter : String?,
  tag : String?,
) -> Array[Case] {
  let out : Array[Case] = []
  for c in bundle.suite.cases {
    if filter is Some(pat) {
      if c.name != pat && !glob_match(pat, c.name) {
        continue
      }
    }
    if tag is Some(want_tag) {
      let ctags = bundle.tags.get(c.name).unwrap_or([])
      if !ctags.contains(want_tag) {
        continue
      }
    }
    out.push(c)
  }
  out
}

///|
/// Verify recorded inbound captures deterministically against a suite contract without OS sockets.
pub fn replay_suite(
  bundle : SuiteBundle,
  captures : Array[CaseCapture],
  filter~ : String? = None,
  tag~ : String? = None,
) -> Result[Array[CaseReport], String] {
  let selected = select_cases(bundle, filter, tag)
  if selected.is_empty() {
    return Err("no matching case found")
  }
  let by_name : Map[String, CaseCapture] = Map([])
  for cap in captures {
    by_name[cap.case_name] = cap
  }
  let reports : Array[CaseReport] = []
  for c in selected {
    match by_name.get(c.name) {
      None =>
        reports.push({
          name: c.name,
          step: 0,
          failure: Some("no recorded capture found for case '\{c.name}'"),
          detail: None,
          transcript: None,
        })
      Some(cap) => {
        let outcome = run_memory_detailed(
          c,
          cap.chunks,
          close_after=cap.close_after,
          vars=bundle.vars,
        )
        reports.push({
          name: c.name,
          step: outcome.step,
          failure: outcome.message,
          detail: outcome.detail,
          transcript: Some(outcome.transcript),
        })
      }
    }
  }
  Ok(reports)
}

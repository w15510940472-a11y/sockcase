///|
/// A user-facing manifest error. The path points to the invalid field.
#derive(Debug)
pub suberror ManifestError {
  Invalid(path~ : String, detail~ : String)
}

///|
/// Get the manifest diagnostic without its MoonBit constructor name.
pub fn ManifestError::message(self : ManifestError) -> String {
  let Invalid(path~, detail~) = self
  "\{path}: \{detail}"
}

///|
fn object_fields(
  value : Json,
  path : String,
) -> Map[String, Json] raise ManifestError {
  match value {
    Object(fields) => fields
    _ => raise Invalid(path~, detail="expected an object")
  }
}

///|
fn only_fields(
  fields : Map[String, Json],
  allowed : Array[String],
  path : String,
) -> Unit raise ManifestError {
  for key, _ in fields {
    guard allowed.contains(key) else {
      raise Invalid(path="\{path}.\{key}", detail="unknown field")
    }
  }
}

///|
fn required(
  fields : Map[String, Json],
  key : String,
  path : String,
) -> Json raise ManifestError {
  match fields.get(key) {
    Some(value) => value
    None => raise Invalid(path="\{path}.\{key}", detail="required field")
  }
}

///|
fn integer(
  value : Json,
  min : Int32,
  max : Int32,
  path : String,
) -> Int32 raise ManifestError {
  if value is Number(n, ..) && n >= min.to_double() && n <= max.to_double() {
    let result = n.to_int()
    if result.to_double() == n {
      return result
    }
  }
  raise Invalid(path~, detail="expected an integer from \{min} to \{max}")
}

///|
fn text_value(value : Json, path : String) -> String raise ManifestError {
  match value {
    String(text) if !text.is_empty() => text
    _ => raise Invalid(path~, detail="expected a nonempty string")
  }
}

///|
fn any_string(value : Json, path : String) -> String raise ManifestError {
  match value {
    String(text) => text
    _ => raise Invalid(path~, detail="expected a string")
  }
}

///|
fn array_value(
  value : Json,
  max : Int32,
  path : String,
) -> Array[Json] raise ManifestError {
  match value {
    Array(values) if !values.is_empty() && values.length() <= max => values
    _ => raise Invalid(path~, detail="expected an array of 1 to \{max} items")
  }
}

///|
fn parse_string_list(
  value : Json,
  max : Int32,
  path : String,
) -> Array[String] raise ManifestError {
  match value {
    Array(values) if values.length() <= max => {
      let out : Array[String] = []
      for idx, item in values {
        out.push(text_value(item, "\{path}[\{idx}]"))
      }
      out
    }
    _ =>
      raise Invalid(path~, detail="expected an array of up to \{max} strings")
  }
}

///|
fn parse_vars_map(
  value : Json,
  path : String,
) -> Map[String, String] raise ManifestError {
  let fields = object_fields(value, path)
  let out : Map[String, String] = Map([])
  for key, v in fields {
    guard valid_var_name(key) else {
      raise Invalid(path="\{path}.\{key}", detail="invalid variable name")
    }
    out[key] = any_string(v, "\{path}.\{key}")
  }
  out
}

///|
fn parse_frame_codec(
  value : Json,
  path : String,
) -> FrameCodec raise ManifestError {
  let name = text_value(value, path)
  match name {
    "line" => Line(strip_cr=true)
    "crlf" => Line(strip_cr=false)
    "content_length" => ContentLength
    "u16be" => U16BE
    "u16le" => U16LE
    "u32be" => U32BE
    "u32le" => U32LE
    _ =>
      raise Invalid(
        path~,
        detail="expected framing 'line', 'crlf', 'content_length', 'u16be', 'u16le', 'u32be', or 'u32le'",
      )
  }
}

///|
fn parse_optional_matcher(
  fields : Map[String, Json],
  path : String,
) -> TextMatch? raise ManifestError {
  let keys = ["exact", "prefix", "suffix", "contains", "glob"]
  let mut found : TextMatch? = None
  for k in keys {
    if fields.get(k) is Some(v) {
      if found is Some(_) {
        raise Invalid(path~, detail="specify at most one text matcher")
      }
      let pattern = any_string(v, "\{path}.\{k}")
      found = Some(
        match k {
          "exact" => Exact(pattern)
          "prefix" => Prefix(pattern)
          "suffix" => Suffix(pattern)
          "contains" => Contains(pattern)
          _ => Glob(pattern)
        },
      )
    }
  }
  found
}

///|
fn parse_save_as(
  fields : Map[String, Json],
  path : String,
) -> String? raise ManifestError {
  match fields.get("save_as") {
    None => None
    Some(v) => {
      let name = text_value(v, "\{path}.save_as")
      guard valid_var_name(name) else {
        raise Invalid(path="\{path}.save_as", detail="invalid variable name")
      }
      Some(name)
    }
  }
}

///|
fn parse_send_chunked(value : Json, path : String) -> Step raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(fields, ["text", "hex", "chunk_size", "delay_ms"], path)
  let bytes = match (fields.get("text"), fields.get("hex")) {
    (Some(v), None) => parse_payload(v, "\{path}.text", is_hex=false)
    (None, Some(v)) => parse_payload(v, "\{path}.hex", is_hex=true)
    _ => raise Invalid(path~, detail="specify exactly one of 'text' or 'hex'")
  }
  let chunk_size = match fields.get("chunk_size") {
    Some(v) => integer(v, 1, max_payload_bytes, "\{path}.chunk_size")
    None => 1
  }
  let delay_ms = match fields.get("delay_ms") {
    Some(v) => integer(v, 0, 5000, "\{path}.delay_ms")
    None => 0
  }
  SendChunked(bytes, chunk_size, delay_ms)
}

///|
fn parse_send_json(value : Json, path : String) -> Step raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(fields, ["payload", "framing"], path)
  let payload = required(fields, "payload", path)
  let framing = match fields.get("framing") {
    Some(v) => parse_frame_codec(v, "\{path}.framing")
    None => Line(strip_cr=true)
  }
  SendJson(payload, framing~)
}

///|
fn parse_expect_line(value : Json, path : String) -> Step raise ManifestError {
  match value {
    String(text) =>
      ExpectFrame(
        Line(strip_cr=true),
        matcher=Some(Exact(text)),
        hex_exact=None,
        save_as=None,
      )
    Object(fields) => {
      only_fields(
        fields,
        [
          "exact", "prefix", "suffix", "contains", "glob", "save_as", "max_bytes",
        ],
        path,
      )
      let matcher = parse_optional_matcher(fields, path)
      let save_as = parse_save_as(fields, path)
      if fields.get("max_bytes") is Some(v) {
        let max_bytes = integer(v, 1, max_payload_bytes, "\{path}.max_bytes")
        ExpectUntil(b"\n", matcher~, save_as~, max_bytes~)
      } else {
        ExpectFrame(Line(strip_cr=true), matcher~, hex_exact=None, save_as~)
      }
    }
    _ => raise Invalid(path~, detail="expected a string or option object")
  }
}

///|
fn parse_expect_until(value : Json, path : String) -> Step raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(
    fields,
    [
      "delimiter", "delimiter_hex", "exact", "prefix", "suffix", "contains", "glob",
      "save_as", "max_bytes",
    ],
    path,
  )
  let delimiter = match (fields.get("delimiter"), fields.get("delimiter_hex")) {
    (Some(v), None) => parse_payload(v, "\{path}.delimiter", is_hex=false)
    (None, Some(v)) => parse_payload(v, "\{path}.delimiter_hex", is_hex=true)
    _ =>
      raise Invalid(
        path~,
        detail="specify exactly one of 'delimiter' or 'delimiter_hex'",
      )
  }
  let matcher = parse_optional_matcher(fields, path)
  let save_as = parse_save_as(fields, path)
  let max_bytes = match fields.get("max_bytes") {
    Some(v) => integer(v, 1, max_payload_bytes, "\{path}.max_bytes")
    None => max_payload_bytes
  }
  ExpectUntil(delimiter, matcher~, save_as~, max_bytes~)
}

///|
fn parse_expect_frame(value : Json, path : String) -> Step raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(
    fields,
    ["codec", "exact", "prefix", "suffix", "contains", "glob", "hex", "save_as"],
    path,
  )
  let codec = match fields.get("codec") {
    Some(v) => parse_frame_codec(v, "\{path}.codec")
    None => U32BE
  }
  let matcher = parse_optional_matcher(fields, path)
  let hex_exact = match fields.get("hex") {
    Some(v) => {
      if matcher is Some(_) {
        raise Invalid(
          path="\{path}.hex",
          detail="cannot combine 'hex' with text matcher",
        )
      }
      Some(parse_payload(v, "\{path}.hex", is_hex=true))
    }
    None => None
  }
  let save_as = parse_save_as(fields, path)
  ExpectFrame(codec, matcher~, hex_exact~, save_as~)
}

///|
fn parse_json_rule_entry(
  path_str : String,
  spec : Json,
  err_path : String,
) -> JsonRule raise ManifestError {
  if parse_json_path(path_str) is Err(msg) {
    raise Invalid(path=err_path, detail=msg)
  }
  match spec {
    Object(op_fields) =>
      if op_fields.contains("exists") ||
        op_fields.contains("type") ||
        op_fields.contains("contains") ||
        op_fields.contains("min_len") ||
        op_fields.contains("eq") {
        only_fields(
          op_fields,
          ["exists", "type", "contains", "min_len", "eq"],
          err_path,
        )
        guard op_fields.length() == 1 else {
          raise Invalid(path=err_path, detail="expected one operator in rule")
        }
        if op_fields.get("exists") is Some(True) {
          { path: path_str, op: Exists, }
        } else if op_fields.get("type") is Some(t) {
          let ty = text_value(t, "\{err_path}.type")
          guard ["string", "number", "bool", "array", "object", "null"].contains(
            ty,
          ) else {
            raise Invalid(path="\{err_path}.type", detail="unknown JSON type")
          }
          { path: path_str, op: TypeOf(ty), }
        } else if op_fields.get("contains") is Some(c) {
          {
            path: path_str,
            op: Contains(any_string(c, "\{err_path}.contains")),
          }
        } else if op_fields.get("min_len") is Some(m) {
          {
            path: path_str,
            op: MinLen(integer(m, 0, max_payload_bytes, "\{err_path}.min_len")),
          }
        } else if op_fields.get("eq") is Some(eq_val) {
          { path: path_str, op: Eq(eq_val), }
        } else {
          raise Invalid(path=err_path, detail="invalid rule operator")
        }
      } else {
        { path: path_str, op: Eq(spec), }
      }
    other => { path: path_str, op: Eq(other), }
  }
}

///|
fn parse_expect_json(value : Json, path : String) -> Step raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(fields, ["framing", "rules", "capture"], path)
  let codec = match fields.get("framing") {
    Some(v) => parse_frame_codec(v, "\{path}.framing")
    None => Line(strip_cr=true)
  }
  let rules : Array[JsonRule] = []
  if fields.get("rules") is Some(rules_json) {
    let rule_map = object_fields(rules_json, "\{path}.rules")
    for json_path, expected in rule_map {
      if !json_path.has_prefix("$") {
        raise Invalid(
          path="\{path}.rules.\{json_path}",
          detail="JSON rule path must start with '$'",
        )
      }
      rules.push(
        parse_json_rule_entry(json_path, expected, "\{path}.rules.\{json_path}"),
      )
    }
  }
  let captures : Array[CaptureSpec] = []
  if fields.get("capture") is Some(cap_json) {
    let cap_map = object_fields(cap_json, "\{path}.capture")
    for var_name, jp in cap_map {
      guard valid_var_name(var_name) else {
        raise Invalid(
          path="\{path}.capture.\{var_name}",
          detail="invalid capture variable name",
        )
      }
      let json_path = text_value(jp, "\{path}.capture.\{var_name}")
      guard json_path.has_prefix("$") else {
        raise Invalid(
          path="\{path}.capture.\{var_name}",
          detail="capture JSON path must start with '$'",
        )
      }
      captures.push({ path: json_path, var_name, })
    }
  }
  ExpectJson(codec, rules, captures)
}

///|
fn parse_step(value : Json, path : String) -> Step raise ManifestError {
  let fields = object_fields(value, path)
  guard fields.length() == 1 else {
    raise Invalid(path~, detail="expected one operation")
  }
  for operation, value in fields {
    let field = "\{path}.\{operation}"
    return match operation {
      "send_text" => Send(parse_payload(value, field, is_hex=false))
      "expect_text" => Expect(parse_payload(value, field, is_hex=false))
      "send_hex" => Send(parse_payload(value, field, is_hex=true))
      "expect_hex" => Expect(parse_payload(value, field, is_hex=true))
      "send_template" => SendTemplate(text_value(value, field), is_hex=false)
      "send_hex_template" => SendTemplate(text_value(value, field), is_hex=true)
      "send_chunked" => parse_send_chunked(value, field)
      "send_json" => parse_send_json(value, field)
      "send_eof" if value is True => SendEof
      "send_eof" => raise Invalid(path=field, detail="expected true")
      "expect_line" => parse_expect_line(value, field)
      "expect_until" => parse_expect_until(value, field)
      "expect_frame" => parse_expect_frame(value, field)
      "expect_json" => parse_expect_json(value, field)
      "expect_eof" if value is True => ExpectEof
      "expect_eof" => raise Invalid(path=field, detail="expected true")
      "quiet_ms" => Quiet(integer(value, 1, 60000, field))
      _ => raise Invalid(path=field, detail="unknown operation")
    }
  }
  raise Invalid(path~, detail="expected one operation")
}

///|
fn is_write_step(step : Step) -> Bool {
  match step {
    Send(_)
    | SendTemplate(_, ..)
    | SendChunked(_, _, _)
    | SendJson(_, ..)
    | SendEof => true
    _ => false
  }
}

///|
fn parse_case_with_defaults(
  value : Json,
  path : String,
  default_timeout : Int32,
  default_tags : Array[String],
) -> (Case, Array[String], String?) raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(
    fields,
    ["name", "timeout_ms", "steps", "tags", "description"],
    path,
  )
  let name = text_value(required(fields, "name", path), "\{path}.name")
  let timeout_ms = match fields.get("timeout_ms") {
    Some(ms) => integer(ms, 1, 60000, "\{path}.timeout_ms")
    None => default_timeout
  }
  let tags : Array[String] = []
  for tag in default_tags {
    tags.push(tag)
  }
  if fields.get("tags") is Some(v) {
    for tag in parse_string_list(v, 32, "\{path}.tags") {
      if !tags.contains(tag) {
        tags.push(tag)
      }
    }
  }
  let description = match fields.get("description") {
    Some(v) => Some(text_value(v, "\{path}.description"))
    None => None
  }
  let steps = array_value(required(fields, "steps", path), 64, "\{path}.steps")
  let commands : Array[Step] = []
  let mut half_closed = false
  for index, step in steps {
    let field = "\{path}.steps[\{index}]"
    let command = parse_step(step, field)
    if half_closed && is_write_step(command) {
      raise Invalid(path=field, detail="cannot write after send_eof")
    }
    if command is SendEof {
      half_closed = true
    }
    if command is ExpectEof && index + 1 < steps.length() {
      raise Invalid(path=field, detail="expect_eof must be the last operation")
    }
    commands.push(command)
  }
  ({ name, timeout_ms, steps: commands, }, tags, description)
}

///|
/// Read a version 1 JSON test suite together with suite variables, tags, and descriptions.
pub fn parse_suite_bundle(
  source : StringView,
) -> SuiteBundle raise ManifestError {
  guard source.length() <= 1048576 else {
    raise Invalid(path="$", detail="manifest exceeds 1,048,576 characters")
  }
  let value = @json.parse(source, reject_duplicate_keys=true) catch {
    err => raise Invalid(path="$", detail="invalid JSON: \{err}")
  }
  let fields = object_fields(value, "$")
  only_fields(fields, ["version", "vars", "defaults", "cases"], "$")
  ignore(integer(required(fields, "version", "$"), 1, 1, "$.version"))
  let vars = match fields.get("vars") {
    Some(v) => parse_vars_map(v, "$.vars")
    None => Map([])
  }
  let mut default_timeout : Int32 = 1000
  let mut default_tags : Array[String] = []
  if fields.get("defaults") is Some(def_val) {
    let def_fields = object_fields(def_val, "$.defaults")
    only_fields(def_fields, ["timeout_ms", "tags"], "$.defaults")
    if def_fields.get("timeout_ms") is Some(ms) {
      default_timeout = integer(ms, 1, 60000, "$.defaults.timeout_ms")
    }
    if def_fields.get("tags") is Some(t) {
      default_tags = parse_string_list(t, 32, "$.defaults.tags")
    }
  }
  let entries = array_value(required(fields, "cases", "$"), 64, "$.cases")
  let cases : Array[Case] = []
  let names : Map[String, Unit] = Map([])
  let tags : Map[String, Array[String]] = Map([])
  let descriptions : Map[String, String] = Map([])
  for index, entry in entries {
    let path = "$.cases[\{index}]"
    let (spec, case_tags, desc) = parse_case_with_defaults(
      entry, path, default_timeout, default_tags,
    )
    guard !names.contains(spec.name) else {
      raise Invalid(path="\{path}.name", detail="duplicate case name")
    }
    names[spec.name] = ()
    cases.push(spec)
    tags[spec.name] = case_tags
    if desc is Some(d) {
      descriptions[spec.name] = d
    }
  }
  { suite: { cases, }, vars, tags, descriptions, }
}

///|
/// Read a version 1 JSON test suite. Reject unknown keys and duplicate case names.
pub fn parse_suite(source : StringView) -> Suite raise ManifestError {
  parse_suite_bundle(source).suite
}

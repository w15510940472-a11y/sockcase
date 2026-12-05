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
      "expect_eof" if value is True => ExpectEof
      "expect_eof" => raise Invalid(path=field, detail="expected true")
      "quiet_ms" => Quiet(integer(value, 1, 60000, field))
      _ => raise Invalid(path=field, detail="unknown operation")
    }
  }
  raise Invalid(path~, detail="expected one operation")
}

///|
fn parse_case(value : Json, path : String) -> Case raise ManifestError {
  let fields = object_fields(value, path)
  only_fields(fields, ["name", "timeout_ms", "steps"], path)
  let name = text_value(required(fields, "name", path), "\{path}.name")
  let timeout_ms = match fields.get("timeout_ms") {
    Some(ms) => integer(ms, 1, 60000, "\{path}.timeout_ms")
    None => 1000
  }
  let steps = array_value(required(fields, "steps", path), 64, "\{path}.steps")
  let commands : Array[Step] = []
  for index, step in steps {
    let field = "\{path}.steps[\{index}]"
    let command = parse_step(step, field)
    if command is ExpectEof && index + 1 < steps.length() {
      raise Invalid(path=field, detail="expect_eof must be the last operation")
    }
    commands.push(command)
  }
  { name, timeout_ms, steps: commands, }
}

///|
/// Read a version 1 JSON test suite. Reject unknown keys and duplicate case names.
pub fn parse_suite(source : StringView) -> Suite raise ManifestError {
  guard source.length() <= 1048576 else {
    raise Invalid(path="$", detail="manifest exceeds 1,048,576 characters")
  }
  let value = @json.parse(source, reject_duplicate_keys=true) catch {
    err => raise Invalid(path="$", detail="invalid JSON: \{err}")
  }
  let fields = object_fields(value, "$")
  only_fields(fields, ["version", "cases"], "$")
  ignore(integer(required(fields, "version", "$"), 1, 1, "$.version"))
  let entries = array_value(required(fields, "cases", "$"), 64, "$.cases")
  let cases : Array[Case] = []
  let names : Map[String, Unit] = Map([])
  for index, entry in entries {
    let path = "$.cases[\{index}]"
    let spec = parse_case(entry, path)
    guard !names.contains(spec.name) else {
      raise Invalid(path="\{path}.name", detail="duplicate case name")
    }
    names[spec.name] = ()
    cases.push(spec)
  }
  { cases, }
}

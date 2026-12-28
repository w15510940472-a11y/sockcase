///|
priv enum PathSeg {
  Field(String)
  Index(Int32)
}

///|
fn parse_json_path(path : String) -> Result[Array[PathSeg], String] {
  if !path.has_prefix("$") {
    return Err("JSON path '\{path}' must start with '$'")
  }
  if path == "$" {
    return Ok([])
  }
  let chars = path.to_array()
  let len = chars.length()
  let segs : Array[PathSeg] = []
  let mut i = 1
  while i < len {
    if chars[i] == '.' {
      i += 1
      let buf = StringBuilder()
      while i < len && chars[i] != '.' && chars[i] != '[' {
        buf.write_char(chars[i])
        i += 1
      }
      let key = buf.to_string()
      if key.is_empty() {
        return Err("empty field segment in JSON path '\{path}'")
      }
      segs.push(Field(key))
    } else if chars[i] == '[' {
      i += 1
      let buf = StringBuilder()
      while i < len && chars[i] != ']' {
        buf.write_char(chars[i])
        i += 1
      }
      if i >= len || chars[i] != ']' {
        return Err("unclosed index bracket in JSON path '\{path}'")
      }
      i += 1
      match parse_nonneg_decimal(buf.to_string()) {
        Some(idx) => segs.push(Index(idx))
        None => return Err("invalid array index in JSON path '\{path}'")
      }
    } else {
      return Err("unexpected character in JSON path '\{path}' at offset \{i}")
    }
  }
  Ok(segs)
}

///|
/// Resolve a simple JSONPath expression (`$`, `$.a.b`, `$.arr[0].name`).
pub fn query_json_path(root : Json, path : String) -> Result[Json, String] {
  let segs = match parse_json_path(path) {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  let mut current = root
  for seg in segs {
    match seg {
      Field(key) =>
        match current {
          Object(fields) =>
            match fields.get(key) {
              Some(v) => current = v
              None => return Err("missing field '\{key}' at path '\{path}'")
            }
          _ => return Err("expected object before '.\{key}' in path '\{path}'")
        }
      Index(idx) =>
        match current {
          Array(items) =>
            if idx >= 0 && idx < items.length() {
              current = items[idx]
            } else {
              return Err(
                "index \{idx} out of bounds (length \{items.length()}) at '\{path}'",
              )
            }
          _ => return Err("expected array before '[\{idx}]' in path '\{path}'")
        }
    }
  }
  Ok(current)
}

///|
fn json_type_name(value : Json) -> String {
  match value {
    Null => "null"
    True | False => "bool"
    Number(_, ..) => "number"
    String(_) => "string"
    Array(_) => "array"
    Object(_) => "object"
  }
}

///|
fn json_to_var_string(value : Json) -> String {
  match value {
    String(text) => text
    Null => "null"
    True => "true"
    False => "false"
    Number(n, ..) => {
      let i = n.to_int()
      if i.to_double() == n {
        i.to_string()
      } else {
        n.to_string()
      }
    }
    other => other.stringify()
  }
}

///|
/// Decode `payload` as UTF-8 JSON, verify every `JsonRule`, and return captured `(var, value)` pairs.
pub fn verify_json_rules(
  payload : Bytes,
  rules : Array[JsonRule],
  captures : Array[CaptureSpec],
  vars : Map[String, String],
) -> Result[Array[(String, String)], String] {
  let text = @utf8.decode(payload[:]) catch {
    _ => return Err("JSON frame is not valid UTF-8")
  }
  let root = @json.parse(text) catch {
    err => return Err("invalid JSON payload: \{err}")
  }
  for rule in rules {
    let actual = match query_json_path(root, rule.path) {
      Ok(v) => v
      Err(msg) => return Err(msg)
    }
    match rule.op {
      Exists => ()
      TypeOf(want_type) => {
        let got = json_type_name(actual)
        if got != want_type {
          return Err("\{rule.path}: expected type '\{want_type}', got '\{got}'")
        }
      }
      Contains(raw) => {
        let want = match interpolate_template(raw, vars) {
          Ok(s) => s
          Err(msg) => return Err(msg)
        }
        match actual {
          String(s) =>
            if !s.contains(want) {
              return Err(
                "\{rule.path}: string \"\{s}\" does not contain \"\{want}\"",
              )
            }
          _ =>
            return Err(
              "\{rule.path}: contains requires a string, got '\{json_type_name(actual)}'",
            )
        }
      }
      MinLen(min_len) =>
        match actual {
          Array(items) =>
            if items.length() < min_len {
              return Err(
                "\{rule.path}: expected at least \{min_len} items, got \{items.length()}",
              )
            }
          String(s) =>
            if s.length() < min_len {
              return Err(
                "\{rule.path}: expected length >= \{min_len}, got \{s.length()}",
              )
            }
          Object(fields) =>
            if fields.length() < min_len {
              return Err(
                "\{rule.path}: expected at least \{min_len} keys, got \{fields.length()}",
              )
            }
          _ =>
            return Err(
              "\{rule.path}: min_len requires array, string, or object",
            )
        }
      Eq(expected_raw) => {
        let expected = match interpolate_json(expected_raw, vars) {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        if actual != expected {
          return Err(
            "\{rule.path}: expected \{expected.stringify()}, got \{actual.stringify()}",
          )
        }
      }
    }
  }
  let captured : Array[(String, String)] = []
  for cap in captures {
    let val = match query_json_path(root, cap.path) {
      Ok(v) => v
      Err(msg) => return Err("capture \{cap.var_name}: \{msg}")
    }
    captured.push((cap.var_name, json_to_var_string(val)))
  }
  Ok(captured)
}

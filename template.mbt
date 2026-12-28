///|
/// Validate that a template variable name uses `[A-Za-z0-9_.-]+`.
fn valid_var_name(name : String) -> Bool {
  if name.is_empty() {
    return false
  }
  for ch in name {
    let ok = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_' ||
      ch == '-' ||
      ch == '.'
    if !ok {
      return false
    }
  }
  true
}

///|
/// Substitute `{{var}}` placeholders using `vars`. Fails cleanly on unclosed or missing variables.
pub fn interpolate_template(
  template : String,
  vars : Map[String, String],
) -> Result[String, String] {
  let chars = template.to_array()
  let out = StringBuilder()
  let len = chars.length()
  let mut i = 0
  while i < len {
    if i + 1 < len && chars[i] == '{' && chars[i + 1] == '{' {
      let mut j = i + 2
      let name_buf = StringBuilder()
      let mut closed = false
      while j + 1 < len {
        if chars[j] == '}' && chars[j + 1] == '}' {
          closed = true
          break
        }
        name_buf.write_char(chars[j])
        j += 1
      }
      if !closed {
        return Err("unclosed template placeholder starting at offset \{i}")
      }
      let key = name_buf.to_string().trim().to_owned()
      if !valid_var_name(key) {
        return Err("invalid template variable name '\{key}'")
      }
      match vars.get(key) {
        Some(value) => out.write_string(value)
        None => return Err("undefined template variable '\{key}'")
      }
      i = j + 2
    } else {
      out.write_char(chars[i])
      i += 1
    }
  }
  Ok(out.to_string())
}

///|
/// Recursively interpolate `{{var}}` placeholders across all strings in a JSON value.
pub fn interpolate_json(
  value : Json,
  vars : Map[String, String],
) -> Result[Json, String] {
  match value {
    String(text) =>
      match interpolate_template(text, vars) {
        Ok(rendered) => Ok(Json::string(rendered))
        Err(msg) => Err(msg)
      }
    Array(items) => {
      let out : Array[Json] = []
      for item in items {
        match interpolate_json(item, vars) {
          Ok(rendered) => out.push(rendered)
          Err(msg) => return Err(msg)
        }
      }
      Ok(Json::array(out))
    }
    Object(fields) => {
      let out : Map[String, Json] = Map([])
      for key, entry in fields {
        match interpolate_json(entry, vars) {
          Ok(rendered) => out[key] = rendered
          Err(msg) => return Err(msg)
        }
      }
      Ok(Json::object(out))
    }
    other => Ok(other)
  }
}

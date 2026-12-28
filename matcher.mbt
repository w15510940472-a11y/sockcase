///|
/// Iterative wildcard matcher supporting `*` (zero or more chars) and `?` (one char).
pub fn glob_match(pattern : String, text : String) -> Bool {
  let pat = pattern.to_array()
  let txt = text.to_array()
  let mut pi = 0
  let mut ti = 0
  let mut star_pi = -1
  let mut star_ti = 0
  while ti < txt.length() {
    if pi < pat.length() && (pat[pi] == '?' || pat[pi] == txt[ti]) {
      pi += 1
      ti += 1
    } else if pi < pat.length() && pat[pi] == '*' {
      star_pi = pi
      star_ti = ti
      pi += 1
    } else if star_pi >= 0 {
      pi = star_pi + 1
      star_ti += 1
      ti = star_ti
    } else {
      return false
    }
  }
  while pi < pat.length() && pat[pi] == '*' {
    pi += 1
  }
  pi == pat.length()
}

///|
/// Check `actual` against `matcher`, substituting any `{{var}}` placeholders in the pattern first.
pub fn match_text(
  actual : String,
  matcher : TextMatch,
  vars : Map[String, String],
) -> Result[Unit, String] {
  match matcher {
    Exact(raw) =>
      match interpolate_template(raw, vars) {
        Err(msg) => Err(msg)
        Ok(want) =>
          if actual == want {
            Ok(())
          } else {
            Err("expected exact text \"\{want}\", got \"\{actual}\"")
          }
      }
    Prefix(raw) =>
      match interpolate_template(raw, vars) {
        Err(msg) => Err(msg)
        Ok(want) =>
          if actual.has_prefix(want) {
            Ok(())
          } else {
            Err("expected prefix \"\{want}\", got \"\{actual}\"")
          }
      }
    Suffix(raw) =>
      match interpolate_template(raw, vars) {
        Err(msg) => Err(msg)
        Ok(want) =>
          if actual.has_suffix(want) {
            Ok(())
          } else {
            Err("expected suffix \"\{want}\", got \"\{actual}\"")
          }
      }
    Contains(raw) =>
      match interpolate_template(raw, vars) {
        Err(msg) => Err(msg)
        Ok(want) =>
          if actual.contains(want) {
            Ok(())
          } else {
            Err("expected substring \"\{want}\", got \"\{actual}\"")
          }
      }
    Glob(raw) =>
      match interpolate_template(raw, vars) {
        Err(msg) => Err(msg)
        Ok(want) =>
          if glob_match(want, actual) {
            Ok(())
          } else {
            Err("expected glob \"\{want}\", got \"\{actual}\"")
          }
      }
  }
}

///|
/// Find the start index of `needle` inside `haystack` starting at `start`.
pub fn find_subbytes(
  haystack : Array[Byte],
  start : Int32,
  needle : Bytes,
) -> Int32? {
  let nlen = needle.length()
  if nlen == 0 {
    return Some(start)
  }
  let hlen = haystack.length()
  if hlen - start < nlen {
    return None
  }
  let limit = hlen - nlen
  for i in start..<=limit {
    let mut matched = true
    for j in 0..<nlen {
      if haystack[i + j] != needle[j] {
        matched = false
        break
      }
    }
    if matched {
      return Some(i)
    }
  }
  None
}

///|
fn hex_digit(n : Int32) -> Char {
  let digits = "0123456789abcdef"
  digits[n & 0xf].to_int().unsafe_to_char()
}

///|
fn hex_byte(b : Byte) -> String {
  let v = b.to_int()
  let hi = hex_digit(v >> 4)
  let lo = hex_digit(v & 0xf)
  "\{hi}\{lo}"
}

///|
fn hex_offset4(offset : Int32) -> String {
  let a = hex_digit((offset >> 12) & 0xf)
  let b = hex_digit((offset >> 8) & 0xf)
  let c = hex_digit((offset >> 4) & 0xf)
  let d = hex_digit(offset & 0xf)
  "\{a}\{b}\{c}\{d}"
}

///|
fn printable_ascii(b : Byte) -> Char {
  let v = b.to_int()
  if v >= 32 && v <= 126 {
    v.unsafe_to_char()
  } else {
    '.'
  }
}

///|
/// Format bytes into canonical 16-byte lines with hex pairs and printable ASCII preview.
pub fn format_hex_ascii(data : Bytes) -> String {
  if data.is_empty() {
    return "<empty>"
  }
  let lines : Array[String] = []
  let len = data.length()
  let mut i = 0
  while i < len {
    let end = if i + 16 < len { i + 16 } else { len }
    let hex_parts : Array[String] = []
    let ascii = StringBuilder()
    for j in i..<end {
      let byte = data[j]
      hex_parts.push(hex_byte(byte))
      ascii.write_char(printable_ascii(byte))
    }
    let missing = 16 - (end - i)
    for _ in 0..<missing {
      hex_parts.push("  ")
    }
    let offset = hex_offset4(i)
    let hex_col = hex_parts.join(" ")
    let ascii_col = ascii.to_string()
    lines.push("\{offset}: \{hex_col}  |\{ascii_col}|")
    i += 16
  }
  lines.join("\n")
}

///|
fn slice_bytes(data : Bytes, start : Int32, max_len : Int32) -> Bytes {
  let len = data.length()
  if start >= len || max_len <= 0 {
    return b""
  }
  let end = if start + max_len < len { start + max_len } else { len }
  let arr : Array[Byte] = []
  for i in start..<end {
    arr.push(data[i])
  }
  Bytes::from_array(arr)
}

///|
/// Render a compact wire diff showing expected vs actual bytes around `mismatch_at`.
pub fn format_byte_diff(
  expected : Bytes,
  actual : Bytes,
  mismatch_at : Int32,
  window~ : Int32 = 16,
) -> String {
  let start = if mismatch_at > 4 { mismatch_at - 4 } else { 0 }
  let exp_slice = format_hex_ascii(slice_bytes(expected, start, window))
  let act_slice = format_hex_ascii(slice_bytes(actual, start, window))
  "diff near byte \{mismatch_at + 1} (showing from offset \{start}):\nexpected:\n\{exp_slice}\nactual:\n\{act_slice}"
}

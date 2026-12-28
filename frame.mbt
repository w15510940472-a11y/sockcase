///|
/// Slice `buf[start..end)` into immutable `Bytes`.
pub fn slice_array_bytes(
  buf : Array[Byte],
  start : Int32,
  end : Int32,
) -> Bytes {
  let out : Array[Byte] = []
  for i in start..<end {
    out.push(buf[i])
  }
  Bytes::from_array(out)
}

///|
/// Encode `payload` according to `codec` (line, Content-Length, or big/little-endian length prefix).
pub fn encode_frame(payload : Bytes, codec : FrameCodec) -> Bytes {
  let len = payload.length()
  let out : Array[Byte] = []
  match codec {
    Line(strip_cr~) => {
      for b in payload {
        out.push(b)
      }
      if !payload.has_suffix(b"\n") {
        if strip_cr {
          out.push(b'\n')
        } else {
          out.push(b'\r')
          out.push(b'\n')
        }
      }
    }
    ContentLength => {
      let header = @utf8.encode("Content-Length: \{len}\r\n\r\n"[:])
      for b in header {
        out.push(b)
      }
      for b in payload {
        out.push(b)
      }
    }
    U16BE => {
      out.push(((len >> 8) & 0xff).to_byte())
      out.push((len & 0xff).to_byte())
      for b in payload {
        out.push(b)
      }
    }
    U16LE => {
      out.push((len & 0xff).to_byte())
      out.push(((len >> 8) & 0xff).to_byte())
      for b in payload {
        out.push(b)
      }
    }
    U32BE => {
      out.push(((len >> 24) & 0xff).to_byte())
      out.push(((len >> 16) & 0xff).to_byte())
      out.push(((len >> 8) & 0xff).to_byte())
      out.push((len & 0xff).to_byte())
      for b in payload {
        out.push(b)
      }
    }
    U32LE => {
      out.push((len & 0xff).to_byte())
      out.push(((len >> 8) & 0xff).to_byte())
      out.push(((len >> 16) & 0xff).to_byte())
      out.push(((len >> 24) & 0xff).to_byte())
      for b in payload {
        out.push(b)
      }
    }
  }
  Bytes::from_array(out)
}

///|
fn parse_nonneg_decimal(text : String) -> Int32? {
  let trimmed = text.trim()
  if trimmed.is_empty() {
    return None
  }
  let mut acc : Int64 = 0
  for ch in trimmed {
    if ch < '0' || ch > '9' {
      return None
    }
    acc = acc * 10L + (ch.to_int() - '0'.to_int()).to_int64()
    if acc > 0x7fffffffL {
      return None
    }
  }
  Some(acc.to_int())
}

///|
fn parse_content_length_header(header_bytes : Bytes) -> Result[Int32, String] {
  let text = @utf8.decode(header_bytes[:]) catch {
    _ => return Err("Content-Length header block is not valid UTF-8")
  }
  let mut found : Int32? = None
  for raw_line in text.split("\n") {
    let line = raw_line.trim().to_owned()
    if line.is_empty() {
      continue
    }
    match line.find(":") {
      Some(colon) => {
        let key = line[:colon].trim().to_owned().to_lower()
        let val = line[colon + 1:].to_owned()
        if key == "content-length" {
          match parse_nonneg_decimal(val) {
            Some(n) => found = Some(n)
            None => return Err("invalid Content-Length value '\{val.trim()}'")
          }
        }
      }
      None => return Err("malformed header line '\{line}'")
    }
  }
  match found {
    Some(n) => Ok(n)
    None => Err("missing Content-Length header")
  }
}

///|
/// Incrementally try decoding one frame from `buf[start..]`.
/// Returns `Ok(None)` if incomplete, `Ok(Some((payload, consumed)))` when complete,
/// or `Err(reason)` on malformed framing or size limit breach.
pub fn try_decode_frame(
  buf : Array[Byte],
  start : Int32,
  codec : FrameCodec,
  max_bytes : Int32,
) -> Result[(Bytes, Int32)?, String] {
  let avail = buf.length() - start
  match codec {
    Line(strip_cr~) =>
      match find_subbytes(buf, start, b"\n") {
        None =>
          if avail > max_bytes {
            Err("line exceeds \{max_bytes} bytes before newline")
          } else {
            Ok(None)
          }
        Some(nl_idx) => {
          let consumed = nl_idx - start + 1
          let mut end = nl_idx
          if strip_cr && end > start && buf[end - 1] == b'\r' {
            end -= 1
          }
          let payload = slice_array_bytes(buf, start, end)
          if payload.length() > max_bytes {
            Err("line payload exceeds \{max_bytes} bytes")
          } else {
            Ok(Some((payload, consumed)))
          }
        }
      }
    ContentLength =>
      match find_subbytes(buf, start, b"\r\n\r\n") {
        None =>
          if avail > 8192 {
            Err("header block exceeds 8192 bytes before CRLFCRLF")
          } else {
            Ok(None)
          }
        Some(sep_idx) => {
          let header_len = sep_idx - start
          if header_len > 8192 {
            return Err("header block exceeds 8192 bytes")
          }
          let header_bytes = slice_array_bytes(buf, start, sep_idx)
          match parse_content_length_header(header_bytes) {
            Err(msg) => Err(msg)
            Ok(body_len) => {
              if body_len > max_bytes {
                return Err(
                  "Content-Length \{body_len} exceeds \{max_bytes} bytes",
                )
              }
              let header_total = header_len + 4
              let total = header_total + body_len
              if avail < total {
                Ok(None)
              } else {
                let payload = slice_array_bytes(
                  buf,
                  start + header_total,
                  start + total,
                )
                Ok(Some((payload, total)))
              }
            }
          }
        }
      }
    U16BE | U16LE => {
      if avail < 2 {
        return Ok(None)
      }
      let b0 = buf[start].to_int()
      let b1 = buf[start + 1].to_int()
      let body_len = match codec {
        U16BE => (b0 << 8) | b1
        _ => b0 | (b1 << 8)
      }
      if body_len > max_bytes {
        return Err("frame length \{body_len} exceeds \{max_bytes} bytes")
      }
      let total = 2 + body_len
      if avail < total {
        Ok(None)
      } else {
        Ok(Some((slice_array_bytes(buf, start + 2, start + total), total)))
      }
    }
    U32BE | U32LE => {
      if avail < 4 {
        return Ok(None)
      }
      let b0 = buf[start].to_int().reinterpret_as_uint()
      let b1 = buf[start + 1].to_int().reinterpret_as_uint()
      let b2 = buf[start + 2].to_int().reinterpret_as_uint()
      let b3 = buf[start + 3].to_int().reinterpret_as_uint()
      let len_u : UInt32 = match codec {
        U32BE => (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        _ => b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
      }
      if len_u > max_bytes.reinterpret_as_uint() {
        return Err("frame length \{len_u} exceeds \{max_bytes} bytes")
      }
      let body_len = len_u.reinterpret_as_int()
      let total = 4 + body_len
      if avail < total {
        Ok(None)
      } else {
        Ok(Some((slice_array_bytes(buf, start + 4, start + total), total)))
      }
    }
  }
}

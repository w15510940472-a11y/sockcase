///|
let max_payload_bytes : Int32 = 65536

///|
fn parse_payload(
  value : Json,
  path : String,
  is_hex~ : Bool,
) -> Bytes raise ManifestError {
  let input = text_value(value, path)
  let bytes = if is_hex {
    @hex.decode(input) catch {
      _ =>
        raise Invalid(
          path~,
          detail="expected an even number of hexadecimal digits",
        )
    }
  } else {
    @utf8.encode(input)
  }
  guard bytes.length() <= max_payload_bytes else {
    raise Invalid(path~, detail="payload exceeds \{max_payload_bytes} bytes")
  }
  bytes
}

///|
/// Decode a saved upsc listing as UTF-8, or as UTF-16 in the byte order
/// identified by its BOM. The initial mark is retained for the text parsers.
pub fn decode_upsc_snapshot(data : BytesView) -> String raise NutError {
  if data.has_prefix(b"\xff\xfe\x00\x00") ||
    data.has_prefix(b"\x00\x00\xfe\xff") {
    raise InvalidArgument("unsupported UTF-32 snapshot")
  }
  try {
    if data.has_prefix(b"\xff\xfe") {
      @utf16.decode(data, endianness=Little)
    } else if data.has_prefix(b"\xfe\xff") {
      @utf16.decode(data, endianness=Big)
    } else {
      @utf8.decode(data)
    }
  } catch {
    _ => raise InvalidArgument("invalid snapshot text encoding")
  }
}

///|
fn snapshot_lines(text : String) -> Iter[StringView] {
  text
  .strip_prefix("\u{FEFF}")
  .unwrap_or(text[:])
  .split("\n")
  .map(line => line.strip_suffix("\r").unwrap_or(line))
}

///|
/// Read the rows of one saved `upsc UPS` listing in their original order.
/// Values may be empty and may contain spaces or additional ": " separators.
/// Blank lines are ignored. Other lines must have a name and a separator.
pub fn parse_upsc_snapshot(text : String) -> Array[Variable] raise NutError {
  let rows = []
  for row in snapshot_lines(text) {
    if row.is_empty() {
      continue
    }
    guard row.find(": ") is Some(i) && i > 0 else {
      raise InvalidArgument("expected a named variable in the upsc snapshot")
    }
    rows.push({ name: row[:i].to_owned(), value: row[i + 2:].to_owned(), })
  }
  rows
}

///|
/// Extract the raw ups.status value from a saved `upsc UPS` variable listing.
/// A missing or repeated row returns None. An empty value returns Some("").
pub fn status_from_upsc_snapshot(text : String) -> String? {
  let mut found = None
  for row in snapshot_lines(text) {
    if row.strip_prefix("ups.status: ") is Some(value) {
      if found is Some(_) {
        return None
      }
      found = Some(value.to_owned())
    }
  }
  found
}

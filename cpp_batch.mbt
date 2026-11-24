///|
/// Read selected UPS maps like NUT 2.8.4 C++ getDevicesVariableValues on complete
/// lines. Copy, sort by UTF-8 bytes and deduplicate names; send every LIST
/// before reading. Raw names follow the aggregate's "VAR " + name construction,
/// including the trailing space for an empty name. Independent C++ frames/words
/// and single-device map projection apply; original C-profile APIs are unchanged.
/// Canonical ERR or a frame/prefix failure omits that UPS; a successful empty map
/// counts as data. Nonempty selection with no success raises NoDeviceData
/// (reference "Invalid device"). Empty input returns {} without IO.
///
/// After a consumed semantic error, try the next device at the current cursor:
/// do not drain or resynchronize. The session stays open, but leftover rows/END
/// can shift subsequent device and GET replies, as in the reference. IO, limits,
/// UTF-8 decoding/error-code validation and missing fields keep local cleanup;
/// this does not reproduce the reference's broader exception catch or unchecked
/// indexing. Map key iteration and full IO/TLS remain different/open.
///
/// ```mbt nocheck
/// let values = session.get_multi_ups_var_values_cpp(["backup", "primary"])
/// // values.get("primary") contains its complete variable-to-values map.
/// ```
pub async fn Session::get_multi_ups_var_values_cpp(
  self : Session,
  devices : Array[String],
) -> Map[String, Map[String, Array[String]]] {
  let names = devices.copy()
  names.sort_by((a, b) => @utf8.encode(a).lexical_compare(@utf8.encode(b)))
  names.dedup()
  let requests = names.map(name => {
    ignore(quote_argument(name))
    "VAR " + name
  })
  let values : Map[String, Map[String, Array[String]]] = Map([])
  if names.is_empty() {
    return values
  }
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    if self.closed {
      raise ConnectionClosed
    }
    let mut complete = false
    defer @async.protect_from_cancel(() => {
      if !complete {
        self.disconnect_unlocked()
      }
    })
    for request in requests {
      self.write("LIST " + request)
    }
    for (name, request) in names.zip(requests) {
      let rows = self.cpp_list_unlocked(request, None) catch {
        Server(_) | Protocol("invalid C++ LIST response") if !self.closed =>
          continue
        error => raise error
      }
      values[name] = cpp_var_map(rows)
    }
    complete = true
    guard !values.is_empty() else { raise NoDeviceData }
    values
  })
}

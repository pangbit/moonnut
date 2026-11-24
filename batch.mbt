///|
/// Read a set of UPS devices on this connection, like the normal pipeline in
/// NUT's C++ getDevicesVariableValues. Input names are copied, deduplicated and
/// ordered by UTF-8 bytes. All LIST requests are sent before reading replies.
/// Complete server errors before BEGIN omit that UPS; empty successful lists
/// remain in the map. If every requested UPS fails, raise NoDeviceData (NUT's
/// "Invalid device"). An empty selection returns an empty map without IO.
/// Values use the existing C-profile LIST parser, not C++ explode. Interrupted
/// or malformed lists retain the existing close-on-failure policy and propagate
/// the error instead of returning partial results. Map key iteration is unsorted.
///
/// ```mbt nocheck
/// let values = session.get_multi_ups_var_values(["backup", "primary"])
/// // values.get("primary") is the complete variable-to-values map, if successful.
/// ```
pub async fn Session::get_multi_ups_var_values(
  self : Session,
  devices : Array[String],
) -> Map[String, Map[String, Array[String]]] {
  let names = devices.copy()
  names.sort_by((a, b) => @utf8.encode(a).lexical_compare(@utf8.encode(b)))
  names.dedup()
  let commands = names.map(name => list_command(["VAR", name]))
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
    for command in commands {
      self.write(command)
    }
    for name in names {
      let result = self.with_list_unlocked(["VAR", name], None, reader => {
        reader.collect_var_values()
      }) catch {
        // Only a complete error before BEGIN is reusable. A failed in-list
        // read has already closed the stream; its error must propagate.
        Server(_) if !self.closed => continue
        error => raise error
      }
      values[name] = result
    }
    complete = true
    guard !values.is_empty() else { raise NoDeviceData }
    values
  })
}

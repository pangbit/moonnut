///|
/// Read UPS names like C++ getDeviceNames. Return unique names in UTF-8 byte
/// order; only this name-list getter omits empty names. Extra row values are
/// ignored. Uses exact C++ LIST frames, raw prefixes and independent word rules.
/// Consumed canonical ERR/frame errors propagate without closing or draining.
/// Later reads use the literal cursor, which may still contain old rows/END.
/// IO/limits/decoding failures keep local cleanup; broad reuse remains open.
/// A missing row name raises Protocol rather than unchecked reference indexing.
///
/// ```mbt nocheck
/// let names = session.get_ups_names_cpp()
/// ```
pub async fn Session::get_ups_names_cpp(self : Session) -> Array[String] {
  self.cpp_list_names("UPS", skip_empty=true)
}

///|
/// Return the sorted, unique addresses registered with one UPS (deviceGetClients).
pub async fn Session::get_device_clients_cpp(
  self : Session,
  ups : String,
) -> Array[String] {
  self.cpp_list_names(cpp_get_request("CLIENT", ups))
}

///|
/// Discover UPS names and read their client address sets on this connection,
/// as in TcpClient::listDeviceClients. Omit UPSes with no registered clients.
/// A failed list raises its error before any result is returned.
pub async fn Session::list_device_clients_cpp(
  self : Session,
) -> Map[String, Array[String]] {
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    if self.closed {
      raise ConnectionClosed
    }
    let devices = cpp_unique_names(
      self.cpp_list_unlocked("UPS", Some("LIST UPS")),
      skip_empty=true,
    )
    let result = Map([])
    for device in devices {
      let request = cpp_get_request("CLIENT", device)
      let addresses = cpp_unique_names(
        self.cpp_list_unlocked(request, Some("LIST " + request)),
      )
      if !addresses.is_empty() {
        result[device] = addresses
      }
    }
    result
  })
}

///|
/// Read all variable names like C++ getDeviceVariableNames. Raw UPS spelling is
/// retained after control validation. Empty names are retained, duplicates are
/// removed, and names are sorted by UTF-8 bytes. See get_ups_names_cpp for limits.
///
/// ```mbt nocheck
/// let names = session.get_var_names_cpp("primary")
/// ```
pub async fn Session::get_var_names_cpp(
  self : Session,
  ups : String,
) -> Array[String] {
  self.cpp_list_names(cpp_get_request("VAR", ups))
}

///|
/// Read writable variable names like C++ getDeviceRWVariableNames. This only
/// lists names; it does not check SET permission or change any variable.
///
/// ```mbt nocheck
/// let names = session.get_rw_var_names_cpp("primary")
/// ```
pub async fn Session::get_rw_var_names_cpp(
  self : Session,
  ups : String,
) -> Array[String] {
  self.cpp_list_names(cpp_get_request("RW", ups))
}

///|
/// Read command names like C++ getDeviceCommandNames, without executing them.
/// The sorted unique result retains empty names, like the reference set.
///
/// ```mbt nocheck
/// let names = session.get_command_names_cpp("primary")
/// ```
pub async fn Session::get_command_names_cpp(
  self : Session,
  ups : String,
) -> Array[String] {
  self.cpp_list_names(cpp_get_request("CMD", ups))
}

///|
/// Read a single UPS's complete variable-to-values map like the C++ public
/// getDeviceVariableValues. One raw-name LIST VAR uses the explicit C++ frames
/// and words; get_all_var_values retains its C profile. Keys are case sensitive,
/// including an empty key, and the last duplicate row replaces all prior values.
/// Values preserve order, empties and duplicates; a name-only row maps to [].
/// Map key iteration is unspecified, unlike std::map's sorted iteration.
/// Consumed semantic errors follow get_ups_names_cpp's cursor/connection rule.
/// IO/limits/decoding failures keep local cleanup; missing row names raise
/// Protocol instead of reproducing unchecked reference indexing.
///
/// ```mbt nocheck
/// let values = session.get_all_var_values_cpp("primary")
/// // values.get("ups.model") may be Some(["电源 #1=A", ""]).
/// ```
pub async fn Session::get_all_var_values_cpp(
  self : Session,
  ups : String,
) -> Map[String, Array[String]] {
  cpp_var_map(self.cpp_list(cpp_get_request("VAR", ups)))
}

///|
fn cpp_var_map(
  rows : Array[Array[String]],
) -> Map[String, Array[String]] raise NutError {
  let values : Map[String, Array[String]] = Map([])
  for row in rows {
    guard !row.is_empty() else { raise Protocol("missing C++ LIST name") }
    values[row[0]] = row[1:].to_owned()
  }
  values
}

///|
async fn Session::cpp_list_names(
  self : Session,
  request : String,
  skip_empty~ : Bool = false,
) -> Array[String] {
  cpp_unique_names(self.cpp_list(request), skip_empty~)
}

///|
fn cpp_unique_names(
  rows : Array[Array[String]],
  skip_empty~ : Bool = false,
) -> Array[String] raise NutError {
  let names : Array[String] = []
  for row in rows {
    guard !row.is_empty() else { raise Protocol("missing C++ LIST name") }
    if !skip_empty || !row[0].is_empty() {
      names.push(row[0])
    }
  }
  names.sort_by((a, b) => @utf8.encode(a).lexical_compare(@utf8.encode(b)))
  names.dedup()
  names
}

///|
/// Follow parseList's exact frames and raw row prefix. A consumed semantic
/// failure discards partial rows and propagates, leaving the cursor/socket as
/// the reference does. It does not omit a device like the aggregate caller.
async fn Session::cpp_list(
  self : Session,
  request : String,
) -> Array[Array[String]] {
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    if self.closed {
      raise ConnectionClosed
    }
    self.cpp_list_unlocked(request, Some("LIST " + request))
  })
}

///|
/// Caller holds the session lock. None reads a queued reply; Some sends first.
/// Consumed canonical ERR/frame errors keep the current cursor without scanning
/// for END. IO/limits/UTF-8 decoding/error-code validation keep local cleanup.
async fn Session::cpp_list_unlocked(
  self : Session,
  request : String,
  command : String?,
) -> Array[Array[String]] {
  let mut complete = false
  defer @async.protect_from_cancel(() => {
    if !complete {
      self.disconnect_unlocked()
    }
  })
  self.received = 0
  if command is Some(command) {
    self.write(command)
  }
  let first = self.raw_bytes()
  cpp_check_error(first) catch {
    Server(_) as error => {
      complete = true
      raise error
    }
    error => raise error
  }
  if first != @utf8.encode("BEGIN LIST " + request) {
    complete = true
    raise Protocol("invalid C++ LIST response")
  }
  let end = @utf8.encode("END LIST " + request)
  let prefix = @utf8.encode(request)
  let rows : Array[Array[String]] = []
  while true {
    let reply = self.raw_bytes()
    cpp_check_error(reply) catch {
      Server(_) as error => {
        complete = true
        raise error
      }
      error => raise error
    }
    if reply == end {
      complete = true
      break
    }
    if rows.length() >= self.max_rows {
      raise LimitExceeded("rows")
    }
    if !reply.has_prefix(prefix) {
      complete = true
      raise Protocol("invalid C++ LIST response")
    }
    rows.push(cpp_words(reply, prefix.length()))
  }
  rows
}

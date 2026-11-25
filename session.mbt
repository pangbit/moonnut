///|
priv enum Transport {
  Clear(@socket.Tcp)
  Secure(@tls.Tls)
}

///|
/// A persistent NUT connection. Call close() or use Client::with_session.
/// Queries are serialized; cancellation during a request closes the stream.
pub struct Session {
  priv mut tcp : @socket.Tcp
  // Retain connection settings, never the initial credentials or login state.
  priv mut reconnect_client : Client
  priv mutex : @async.Mutex
  priv mut closed : Bool
  priv timeout_ms : Int32?
  priv max_rows : Int32
  priv mut transport : Transport
  priv mut pending : Bytes
  priv mut offset : Int32
  priv mut received : Int32
  priv max_response_bytes : Int32
  priv max_line_bytes : Int32
  priv read_timeout_ms : Int32
}

///|
async fn Session::write(self : Session, line : String) -> Unit {
  match self.transport {
    Clear(tcp) => tcp.write(line + "\n")
    Secure(tls) => tls.write(line + "\n")
  }
}

///|
/// One-byte STARTTLS reads prevent reading encrypted data into a cleartext
/// buffer. Normal replies use a bounded buffer and retain fragmented lines.
async fn Session::raw_bytes(
  self : Session,
  handshake~ : Bool = false,
  read_timeout_ms? : Int32,
  fragment_bytes? : Int32,
) -> Bytes {
  let buffer = @buffer.Buffer()
  // Without a caller limit, a longer line still raises before reaching this
  // loop bound. In fragment mode, check the bound before consuming another byte.
  let limit = fragment_bytes.unwrap_or(self.max_line_bytes + 1)
  while buffer.length() < limit {
    if self.offset == self.pending.length() {
      let chunk = @async.with_timeout(
        read_timeout_ms.unwrap_or(self.read_timeout_ms),
        () => {
          match self.transport {
            Clear(tcp) =>
              tcp.read_some(max_len=if handshake { 1 } else { 4096 })
            Secure(tls) => tls.read_some(max_len=4096)
          }
        },
      )
      match chunk {
        None => raise UnexpectedEof
        Some(bytes) => {
          self.pending = bytes
          self.offset = 0
        }
      }
    }
    let byte = self.pending[self.offset]
    self.offset += 1
    self.received += 1
    if self.received > self.max_response_bytes {
      raise LimitExceeded("response")
    }
    if byte == b'\n' {
      return buffer.to_bytes()
    }
    if buffer.length() >= self.max_line_bytes {
      raise LimitExceeded("line")
    }
    buffer.write_byte(byte)
  } nobreak {
    buffer.to_bytes()
  }
}

///|
async fn Session::raw_line(
  self : Session,
  handshake~ : Bool = false,
  read_timeout_ms? : Int32,
) -> String {
  let bytes = self.raw_bytes(handshake~, read_timeout_ms?)
  let len = bytes.length()
  try {
    if len > 0 && bytes[len - 1] == b'\r' {
      @utf8.decode(bytes[:len - 1])
    } else {
      @utf8.decode(bytes)
    }
  } catch {
    _ => raise Protocol("invalid UTF-8 response")
  }
}

///|
async fn Session::line(self : Session) -> Array[String] {
  let (tokens, diagnostics) = parse_response(self.raw_bytes())
  if !diagnostics.is_empty() {
    // parseconf diagnostics do not determine whether the reply is usable.
    @stdio.stderr.write(diagnostics) catch {
      _ => ()
    }
  }
  if tokens.is_empty() {
    raise Protocol("empty response")
  }
  check_server(tokens)
  tokens
}

///|
async fn[T] with_optional_timeout(timeout : Int32?, run : async () -> T) -> T {
  match timeout {
    Some(ms) => @async.with_timeout(ms, run)
    None => run()
  }
}

///|
/// Consume one complete reply while holding the connection lock. A server
/// error before the list begins is a complete response; an incomplete list,
/// transport failure, timeout or cancellation makes the stream unusable.
async fn Session::query(
  self : Session,
  command : String,
  header : Array[String],
  list : Bool,
  read_line~ : async (Session) -> Array[String] = Session::line,
  row_values~ : Int32 = 2,
  allow_extra_values~ : Bool = false,
  raw~ : Bool = false,
  check_errors~ : Bool = true,
  close_after~ : Bool = false,
  read_timeout_ms? : Int32,
) -> Array[Array[String]] {
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    self.query_unlocked(
      command,
      header,
      list,
      read_line~,
      row_values~,
      allow_extra_values~,
      raw~,
      check_errors~,
      close_after~,
      read_timeout_ms?,
    )
  })
}

///|
/// The caller holds the request lock and applies the operation timeout.
async fn Session::query_unlocked(
  self : Session,
  command : String,
  header : Array[String],
  list : Bool,
  read_line~ : async (Session) -> Array[String] = Session::line,
  row_values~ : Int32 = 2,
  allow_extra_values~ : Bool = false,
  raw~ : Bool = false,
  check_errors~ : Bool = true,
  close_after~ : Bool = false,
  read_timeout_ms? : Int32,
) -> Array[Array[String]] {
  if self.closed {
    raise ConnectionClosed
  }
  let mut complete = false
  let mut in_list = false
  defer @async.protect_from_cancel(() => {
    if close_after {
      // LOGOUT was already sent; do not replay it when its reply fails.
      self.close()
    } else if !complete {
      self.disconnect_unlocked()
    }
  })
  self.received = 0
  let result = try {
    self.write(command)
    if raw {
      let reply = self.raw_line(read_timeout_ms?)
      if reply.is_empty() {
        raise Protocol("empty response")
      }
      if check_errors && reply.has_prefix("ERR ") {
        check_server(parse_line(reply))
      }
      [[reply]]
    } else if !list {
      [read_line(self)]
    } else {
      expect_echo(read_line(self), ["BEGIN", "LIST"] + header)
      in_list = true
      let end = ["END", "LIST"] + header
      let rows : Array[Array[String]] = []
      while true {
        let row = read_line(self)
        if row.length() == end.length() && row[0] == "END" && row[1] == "LIST" {
          expect_echo(row, end)
          break
        }
        if rows.length() >= self.max_rows {
          raise LimitExceeded("rows")
        }
        let fields = row.length() - header.length()
        if fields < row_values || (!allow_extra_values && fields > row_values) {
          raise Protocol("invalid list row shape")
        }
        for i in 0..<header.length() {
          if !row[i].equal_ignore_ascii_case(header[i]) {
            raise Protocol("invalid list row header")
          }
        }
        rows.push(row)
      }
      rows
    }
  } catch {
    Server(_) as error => {
      complete = !in_list
      raise error
    }
    error => raise error
  }
  complete = true
  result
}

///|
/// Send LOGOUT and close without reading Goodbye, like upscli_disconnect.
/// Serialization waits for the active request. Cleanup IO is bounded by the
/// configured read timeout; errors are ignored and the transport always closes.
/// Call outside with_list's callback, which holds the session lock.
///
/// ```mbt nocheck
/// let session = client.connect()
/// defer session.close()
/// println(session.get_server_version())
/// session.disconnect()
/// ```
pub async fn Session::disconnect(self : Session) -> Unit {
  self.mutex.acquire()
  defer self.mutex.release()
  self.disconnect_unlocked()
}

///|
async fn Session::disconnect_unlocked(self : Session) -> Unit {
  if self.closed {
    return
  }
  defer self.close()
  @async.with_timeout(self.read_timeout_ms, () => {
    self.write("LOGOUT")
    match self.transport {
      Secure(tls) => tls.shutdown()
      Clear(_) => ()
    }
  }) catch {
    _ => ()
  }
}

///|
/// Close immediately without protocol IO. Safe to call more than once.
pub fn Session::close(self : Session) -> Unit {
  if !self.closed {
    self.closed = true
    match self.transport {
      Secure(tls) => tls.close()
      _ => ()
    }
    self.tcp.close()
  }
}

///|
/// Explicitly open a fresh transport to the saved target on this Session.
/// Existing device/child handles keep their binding and use the new stream.
/// The previous transport closes locally after any active request finishes;
/// failed/cancelled attempts leave the Session closed and may be retried.
///
/// Reuse the original TLS/timeout/limit settings, but never retain or replay
/// credentials, LOGIN, tracking settings or device requests. Authenticate again
/// explicitly if needed. Call outside with_list's callback, which holds the lock.
/// Unlike the reference's live connect(), replacing an open stream closes it
/// and discards buffered replies rather than leaking the previous descriptor.
///
/// ```mbt nocheck
/// session.close()
/// session.reconnect()
/// let values = variable.get_value() // same handle, fresh connection
/// ```
pub async fn Session::reconnect(self : Session) -> Unit {
  self.replace_connection(None)
}

///|
/// Select an explicit new endpoint and reconnect this Session and its bound
/// objects there. Invalid input leaves the current stream in place. Once
/// replacement starts, a failed connection leaves the new endpoint saved for
/// a later reconnect(). The same serialization and cleanup as reconnect() apply.
pub async fn Session::reconnect_to(
  self : Session,
  target : HostEndpoint,
) -> Unit {
  check_host_port(target.host, target.port)
  ignore(quote_argument(target.host))
  self.replace_connection(Some(target))
}

///|
async fn Session::replace_connection(
  self : Session,
  target : HostEndpoint?,
) -> Unit {
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    self.close()
    if target is Some(endpoint) {
      self.reconnect_client = {
        ..self.reconnect_client,
        host: endpoint.host,
        port: endpoint.port,
      }
    }
    let fresh = self.reconnect_client.connect()
    // No suspension during adoption: connection failures are cleaned up by
    // Client::connect; the original Session remains closed until fully ready.
    self.tcp = fresh.tcp
    self.transport = fresh.transport
    self.pending = fresh.pending
    self.offset = fresh.offset
    self.received = fresh.received
    self.closed = false
  })
}

///|
/// Return the configured reconnect target, including while this Session is closed.
pub fn Session::get_endpoint(self : Session) -> HostEndpoint {
  self.reconnect_client.get_endpoint()
}

///|
/// Read this Session's C++ timeout setting in signed seconds, even after close.
pub fn Session::get_timeout_cpp(self : Session) -> Int64 {
  self.reconnect_client.get_timeout_cpp()
}

///|
/// Store the C++ timeout setting across close and reconnect. Transport
/// deadlines still come from the millisecond options on Client::new.
pub fn Session::set_timeout_cpp(self : Session, seconds : Int64) -> Unit {
  self.reconnect_client.set_timeout_cpp(seconds)
}

///|
pub fn Session::is_closed(self : Session) -> Bool {
  self.closed
}

///|
/// Encryption status only; unverified TLS does not authenticate the server.
pub fn Session::is_tls(self : Session) -> Bool {
  !self.closed && self.transport is Secure(_)
}

///|
pub async fn Session::set_username(self : Session, username : String) -> Unit {
  expect(self.query("USERNAME " + quote_argument(username), [], false)[0], [
    "OK",
  ])
}

///|
pub async fn Session::set_password(self : Session, password : String) -> Unit {
  expect(self.query("PASSWORD " + quote_argument(password), [], false)[0], [
    "OK",
  ])
}

///|
/// Register this connection as a power consumer. This changes NUMLOGINS and
/// LIST CLIENT; it is not a read-only credential probe.
pub async fn Session::login(self : Session, ups : String) -> Unit {
  expect(self.query("LOGIN " + quote_argument(ups), [], false)[0], ["OK"])
}

///|
/// Read the server's Goodbye response and close even if LOGOUT fails.
pub async fn Session::logout(self : Session) -> Unit {
  expect(self.query("LOGOUT", [], false, close_after=true)[0], ["OK", "Goodbye"])
}

///|
pub async fn Session::set_tracking(self : Session, enabled : Bool) -> Unit {
  expect(
    self.query(
      "SET TRACKING " + (if enabled { "ON" } else { "OFF" }),
      [],
      false,
    )[0],
    ["OK"],
  )
}

///|
pub async fn Session::get_tracking(self : Session) -> Bool {
  match self.query("GET TRACKING", [], false)[0] {
    ["ON"] => true
    ["OFF"] => false
    _ => raise Protocol("invalid tracking state")
  }
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum TrackingStatus {
  Pending
  Success
  Unknown
  InvalidArgument
  Failed
}

///|
/// Query an ID without issuing or retrying any operation. ERR UNKNOWN, FAILED
/// and INVALID-ARGUMENT are tracking outcomes; other server errors still raise.
pub async fn Session::get_tracking_status(
  self : Session,
  id : String,
) -> TrackingStatus {
  let reply = self.query(
      get_command(["TRACKING", id]),
      [],
      false,
      raw=true,
      check_errors=false,
    )[0][0]
  match reply {
    "PENDING" => Pending
    "SUCCESS" => Success
    "ERR UNKNOWN" => Unknown
    "ERR INVALID-ARGUMENT" => TrackingStatus::InvalidArgument
    "ERR FAILED" => Failed
    _ => {
      check_server(parse_line(reply))
      raise Protocol("invalid tracking result")
    }
  }
}

///|
pub extend TrackingStatus with Eq::{equal, not_equal}

///|
pub extend TrackingStatus with @debug.Debug::{to_repr}

///|
/// Exchange one complete command line and one raw reply (including ERR).
/// Intended for single-line protocol/CLI mappings; LIST and STARTTLS are rejected.
/// Arguments are already formatted by the caller. Never reconnects or retries.
pub async fn Session::request_line(
  self : Session,
  command : String,
  read_timeout_ms? : Int32,
) -> String {
  if read_timeout_ms is Some(ms) && ms <= 0 {
    raise NutError::InvalidArgument("invalid read timeout")
  }
  let tokens = parse_line(command)
  if tokens.is_empty() ||
    tokens[0].equal_ignore_ascii_case("LIST") ||
    tokens[0].equal_ignore_ascii_case("STARTTLS") {
    raise NutError::InvalidArgument("expected a single-reply command")
  }
  let reply = self.query(
      command,
      [],
      false,
      raw=true,
      check_errors=false,
      close_after=tokens[0].equal_ignore_ascii_case("LOGOUT"),
      read_timeout_ms?,
    )[0][0]
  let begin_list = "BEGIN LIST"
  let unexpected_list = reply.length() >= begin_list.length() &&
    reply[:begin_list.length()].equal_ignore_ascii_case(begin_list) &&
    (
      reply.length() == begin_list.length() ||
      reply[begin_list.length():].has_prefix(" ") ||
      reply[begin_list.length():].has_prefix("\t")
    )
  if unexpected_list {
    self.close()
    raise Protocol("unexpected list response")
  }
  reply
}

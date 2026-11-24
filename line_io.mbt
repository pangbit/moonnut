///|
/// Send a caller-formatted buffer without reading a response or adding LF.
/// Like upscli_sendline, the buffer must be nonempty; callers supply framing.
/// Calls are serialized individually, not as a send/read transaction. Do not
/// interleave another query while this caller still owns unread responses.
/// Existing operation timeout and failure cleanup apply. The optional positive
/// write_timeout_ms bounds this write; it is not C's zero-second readiness poll.
///
/// ```mbt nocheck
/// session.sendline(b"VER\n")
/// let reply = session.readline()
/// ```
pub async fn Session::sendline(
  self : Session,
  data : Bytes,
  write_timeout_ms? : Int32,
) -> Unit {
  if data.length() == 0 || (write_timeout_ms is Some(ms) && ms <= 0) {
    raise NutError::InvalidArgument(
      "empty send buffer or invalid write timeout",
    )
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
    with_optional_timeout(write_timeout_ms, () => {
      match self.transport {
        Clear(tcp) => tcp.write(data)
        Secure(tls) => tls.write(data)
      }
    })
    complete = true
  })
}

///|
/// Read one raw byte line without sending a command, consuming only LF.
/// Preserve CR, empty lines and ERR text; perform no token/error decoding.
/// Buffered later lines stay available to the next read. Existing response/line
/// limits apply per call; an incomplete read, EOF, timeout or cancellation uses
/// existing disconnect cleanup. read_timeout_ms is positive and restarts for
/// each transport read, while the configured overall timeout includes lock wait.
///
/// ```mbt nocheck
/// session.sendline(b"LIST VAR demo\n")
/// let header = session.readline()
/// ```
pub async fn Session::readline(
  self : Session,
  read_timeout_ms? : Int32,
) -> Bytes {
  self.read_line_bytes(read_timeout_ms?)
}

///|
/// Read with the caller buffer size of NUT's upscli_readline. Return at most
/// buffer_size - 1 bytes, omitting C's terminal NUL. A full fragment leaves
/// the next byte (even LF) for another read; size 1 does no IO on an open Session.
/// Smaller results at size > 1 consume LF. The cursor and cleanup are shared
/// with readline(); configured byte limits and timeouts apply to each call.
/// A closed connection is reported before an invalid buffer size.
///
/// ```mbt nocheck
/// session.sendline(b"VER\n")
/// let first = session.readline_c(8)
/// // If first.length() == 7, continue reading from the same cursor.
/// ```
pub async fn Session::readline_c(
  self : Session,
  buffer_size : Int32,
  read_timeout_ms? : Int32,
) -> Bytes {
  self.read_line_bytes(read_timeout_ms?, buffer_size~)
}

///|
async fn Session::read_line_bytes(
  self : Session,
  read_timeout_ms? : Int32,
  buffer_size? : Int32,
) -> Bytes {
  if read_timeout_ms is Some(ms) && ms <= 0 {
    raise NutError::InvalidArgument("invalid read timeout")
  }
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    if self.closed {
      raise ConnectionClosed
    }
    if buffer_size is Some(size) && size < 1 {
      raise NutError::InvalidArgument("invalid C line buffer size")
    }
    let fragment_bytes = buffer_size.map(size => size - 1)
    let mut complete = false
    defer @async.protect_from_cancel(() => {
      if !complete {
        self.disconnect_unlocked()
      }
    })
    self.received = 0
    let line = self.raw_bytes(read_timeout_ms?, fragment_bytes?)
    complete = true
    line
  })
}

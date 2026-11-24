///|
/// Read one variable with NUT 2.8.4 C++ getDeviceVariableValue wire/value
/// semantics. Names are concatenated verbatim after control validation; the
/// echoed prefix is byte- and case-sensitive. Values use C++ explode, preserving
/// UTF-8, #, = and tabs rather than the C parseconf profile of get_var_values.
/// Empty values, duplicate values and their order are retained.
///
/// Existing connection, TLS, limits and incomplete-read cleanup still apply.
/// Invalid UTF-8 byte values and malformed ERR are not C++ compatibility claims.
///
/// ```mbt nocheck
/// let values = session.get_var_values_cpp("demo", "ups.model")
/// // ["电源 #1=A"] is retained as one UTF-8 value.
/// ```
pub async fn Session::get_var_values_cpp(
  self : Session,
  ups : String,
  name : String,
) -> Array[String] {
  self.cpp_get(cpp_var_request(ups, name))
}

///|
/// Shared fixed-C++ GET path. The request is constructed and validated before
/// acquiring the connection lock; parsing does not change the session profile.
async fn Session::cpp_get(self : Session, request : String) -> Array[String] {
  self.cpp_query("GET " + request, reply => cpp_get_values(reply, request))
}

///|
/// One complete C++ reply with the existing lock, budget, timeout and cleanup.
/// Keep parsing inside the same scope, after marking the line consumed.
async fn[T] Session::cpp_query(
  self : Session,
  command : String,
  parse : (Bytes) -> T raise NutError,
) -> T {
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
    self.received = 0
    self.write(command)
    let reply = self.raw_bytes()
    // A single complete line is consumed even if its echo is invalid. Like
    // the existing GET API, that does not leave an unread reply in the stream.
    complete = true
    parse(reply)
  })
}

///|
fn cpp_var_request(ups : String, name : String) -> String raise NutError {
  cpp_get_request("VAR", ups + " " + name)
}

///|
/// C++ GET/LIST appends a space and params only when the entire params is nonempty.
/// subcommand is an internal constant; user-supplied names remain raw strings.
fn cpp_get_request(
  subcommand : String,
  params : String,
) -> String raise NutError {
  ignore(quote_argument(params))
  if params.is_empty() {
    subcommand
  } else {
    subcommand + " " + params
  }
}

///|
priv enum CppWordState {
  Start
  Simple
  Quoted
  SimpleEscape
  QuotedEscape
}

///|
fn cpp_utf8(bytes : Bytes) -> String raise NutError {
  @utf8.decode(bytes) catch {
    _ => raise Protocol("invalid UTF-8 C++ value")
  }
}

///|
/// Byte-state transitions follow the fixed C++ explode, not parseconf. In its
/// uncommon escape branch '\\' + c is integer addition followed by char
/// conversion; preserve that operation rather than silently fixing upstream.
fn cpp_get_values(
  reply : Bytes,
  request : String,
) -> Array[String] raise NutError {
  cpp_check_error(reply)
  let prefix = @utf8.encode(request)
  guard reply.has_prefix(prefix) else {
    raise Protocol("invalid C++ GET response")
  }
  cpp_words(reply, prefix.length())
}

///|
fn cpp_check_error(reply : Bytes) -> Unit raise NutError {
  if reply.has_prefix(b"ERR ") {
    check_server(["ERR", cpp_utf8(reply[4:].to_owned())])
  }
}

///|
/// Shared C++ explode rules for GET values and LIST rows, starting after the
/// raw byte prefix. Frame validation belongs to the caller.
fn cpp_words(reply : Bytes, begin : Int32) -> Array[String] raise NutError {
  let values : Array[String] = []
  let word = @buffer.Buffer()
  let mut state : CppWordState = Start
  for byte in reply[begin:] {
    match state {
      Start =>
        match byte {
          b' ' => ()
          b'"' => state = Quoted
          b'\\' => state = SimpleEscape
          _ => {
            word.write_byte(byte)
            state = Simple
          }
        }
      Simple =>
        match byte {
          b' ' | b'"' => {
            values.push(cpp_utf8(word.to_bytes()))
            word.reset()
            state = if byte == b' ' { Start } else { Quoted }
          }
          b'\\' => state = SimpleEscape
          _ => word.write_byte(byte)
        }
      Quoted =>
        match byte {
          b'"' => {
            values.push(cpp_utf8(word.to_bytes()))
            word.reset()
            state = Start
          }
          b'\\' => state = QuotedEscape
          _ => word.write_byte(byte)
        }
      SimpleEscape | QuotedEscape => {
        let simple = state is SimpleEscape
        word.write_byte(
          if byte == b'\\' || byte == b'"' || (simple && byte == b' ') {
            byte
          } else {
            (b'\\'.to_int() + byte.to_int()).to_byte()
          },
        )
        state = if simple { Simple } else { Quoted }
      }
    }
  }
  if !word.is_empty() {
    values.push(cpp_utf8(word.to_bytes()))
  }
  values
}

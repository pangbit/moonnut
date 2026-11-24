///|
#external
priv type Listener

///|
#borrow(path, status)
extern "C" fn unix_server_open(path : Bytes, status : Ref[Int32]) -> Listener = "moonnut_sched_server_open"

///|
#borrow(path)
extern "C" fn unix_connect(path : Bytes) -> Int32 = "moonnut_sched_connect"

///|
extern "C" fn unix_accept(listener : Listener, timeout_ms : Int32) -> Int32 = "moonnut_sched_accept"

///|
#borrow(status)
extern "C" fn unix_read_line(
  fd : Int32,
  timeout_ms : Int32,
  status : Ref[Int32],
) -> Bytes = "moonnut_sched_read_line"

///|
#borrow(data)
extern "C" fn unix_write_all(fd : Int32, data : Bytes) -> Int32 = "moonnut_sched_write_all"

///|
extern "C" fn unix_close(fd : Int32) -> Unit = "moonnut_sched_close"

///|
extern "C" fn unix_close_server(listener : Listener) -> Unit = "moonnut_sched_close_server"

///|
fn socket_error(operation : String, status : Int32) -> SchedFailure {
  SchedFailure("Error: " + operation + " failed (" + status.to_string() + ")")
}

///|
fn open_server(path : String) -> Listener raise SchedFailure {
  let status : Ref[Int32] = { val: 0, }
  let listener = unix_server_open(@utf8.encode(path), status)
  if status.val < 0 {
    raise socket_error("scheduler listener", status.val)
  }
  listener
}

///|
fn accept_client(listener : Listener) -> Int32 raise SchedFailure {
  let client = unix_accept(listener, 100)
  if client < 0 {
    raise socket_error("scheduler accept", client)
  }
  client
}

///|
fn read_socket(fd : Int32) -> Bytes? raise SchedFailure {
  let status : Ref[Int32] = { val: 0, }
  let data = unix_read_line(fd, 1000, status)
  if status.val < 0 {
    raise socket_error("scheduler read", status.val)
  }
  if status.val == 0 {
    None
  } else {
    Some(data)
  }
}

///|
fn write_socket(fd : Int32, data : Bytes) -> Unit raise SchedFailure {
  let status = unix_write_all(fd, data)
  if status < 0 {
    raise socket_error("scheduler write", status)
  }
}

///|
fn send_request(
  pipefn : String,
  command : String,
  missing_ok~ : Bool = false,
) -> Unit raise SchedFailure {
  let fd = unix_connect(@utf8.encode(pipefn))
  if fd < 0 {
    if missing_ok {
      return
    }
    raise socket_error("scheduler connect; start --serve first", fd)
  }
  defer unix_close(fd)
  write_socket(fd, @utf8.encode(command))
  guard read_socket(fd) is Some(reply) else {
    raise SchedFailure("Error: scheduler returned no confirmation")
  }
  let confirmed = @utf8.decode(reply) catch {
    _ => raise SchedFailure("Error: invalid scheduler confirmation")
  }
  if !confirmed.has_prefix("OK") {
    raise SchedFailure("Error: scheduler rejected the command")
  }
}

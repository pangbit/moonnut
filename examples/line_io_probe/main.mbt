///|
async fn zero_capacity_result(session : @moonnut.Session) -> String {
  try {
    ignore(session.readline_c(0))
    "returned"
  } catch {
    @moonnut.NutError::InvalidArgument(_) => "invalid-argument"
    @moonnut.NutError::ConnectionClosed => "connection-closed"
    error => raise error
  }
}

///|
async fn observe_fragments(
  session : @moonnut.Session,
  mode : String,
) -> @json.Json {
  if mode == "fragments" {
    let open_zero = zero_capacity_result(session)
    let parts = [@utf8.decode(session.readline_c(1))]
    session.sendline(b"VER\n")
    for size in [3, 8, 5, 7, 3, 8] {
      parts.push(@utf8.decode(session.readline_c(size)))
    }
    session.disconnect()
    let closed_zero = zero_capacity_result(session)
    return {
      "parts": @json.to_json(parts),
      "open_zero": @json.to_json(open_zero),
      "closed_zero": @json.to_json(closed_zero),
    }
  }
  session.sendline(b"VER\n")
  let prefix = @utf8.decode(session.readline_c(3))
  let failed = try {
    ignore(session.readline_c(4, read_timeout_ms=1000))
    false
  } catch {
    _ => true
  }
  let closed = session.is_closed()
  let subsequent_failed = try {
    ignore(session.readline_c(4))
    false
  } catch {
    _ => true
  }
  @json.to_json([
    prefix,
    if failed {
      "failed"
    } else {
      "returned"
    },
    if closed {
      "closed"
    } else {
      "open"
    },
    if subsequent_failed {
      "read-failed"
    } else {
      "read-returned"
    },
  ])
}

///|
async fn observe(session : @moonnut.Session, mode : String) -> @json.Json {
  if mode.has_prefix("fragment") {
    return observe_fragments(session, mode)
  }
  if mode == "closed" {
    session.disconnect()
    let send_failed = try {
      session.sendline(b"VER\n")
      false
    } catch {
      _ => true
    }
    let read_failed = try {
      ignore(session.readline())
      false
    } catch {
      _ => true
    }
    return {
      "send_failed": @json.to_json(send_failed),
      "read_failed": @json.to_json(read_failed),
      "closed": @json.to_json(session.is_closed()),
    }
  }
  if mode == "pipeline" {
    session.sendline(b"VER\n")
    session.sendline(b"NETVER\n", write_timeout_ms=1000)
    return @json.to_json([
      @utf8.decode(session.readline()),
      @utf8.decode(session.readline(read_timeout_ms=1000)),
    ])
  }
  if mode == "list" {
    session.sendline(b"LI")
    session.sendline(b"ST VAR demo\n")
    let lines = []
    for _ in 0..<3 {
      lines.push(@utf8.decode(session.readline()))
    }
    return @json.to_json(lines)
  }
  if mode == "raw" {
    let lines = []
    for query in [b"GET TRACKING\n", b"GET UNKNOWN\n", b"VER\n"] {
      session.sendline(query)
      lines.push(@utf8.decode(session.readline()))
    }
    return @json.to_json(lines)
  }
  session.sendline(b"VER\n")
  if mode == "progress" {
    return @json.to_json([@utf8.decode(session.readline(read_timeout_ms=1000))])
  }
  let failed = try {
    ignore(session.readline(read_timeout_ms=1000))
    false
  } catch {
    _ => true
  }
  let closed = session.is_closed()
  let subsequent_failed = try {
    ignore(session.readline())
    false
  } catch {
    _ => true
  }
  {
    "failed": @json.to_json(failed),
    "closed": @json.to_json(closed),
    "subsequent_failed": @json.to_json(subsequent_failed),
  }
}

///|
async fn main {
  let args = @env.args()
  guard args.length() == 3 else { fail("expected PORT MODE") }
  let session = @moonnut.Client::new(
    "127.0.0.1",
    port=@string.parse_int(args[1]),
    security=@moonnut.Plaintext,
    read_timeout_ms=if args[2] == "progress" { 50 } else { 5000 },
  ).connect()
  defer session.close()
  let result = observe(session, args[2])
  session.disconnect()
  println(result.stringify())
}

///|
priv struct Service {
  client : @moonnut.Client
  mut session : @moonnut.Session?
  mut unreported_connect_failure : Bool
}

///|
async fn Service::connect(self : Service) -> Unit {
  self.session = Some(self.client.connect()) catch { _ => None }
  self.unreported_connect_failure = self.session is None
}

///|
async fn Service::sample(self : Service, ups : String, retry~ : Bool) -> Json {
  let endpoint = self.client.get_endpoint()
  let fields : Map[String, Json] = {
    "host": @json.to_json(endpoint.host),
    "port": @json.to_json(endpoint.port),
    "ups": @json.to_json(ups),
  }
  if self.session is None && retry {
    self.connect()
  }
  guard self.session is Some(session) else {
    let reason = if self.unreported_connect_failure {
      "connect_failed"
    } else {
      "disconnected"
    }
    self.unreported_connect_failure = false
    fields["error"] = @json.to_json(reason)
    return @json.Json::object(fields)
  }
  if session.is_closed() {
    if !retry {
      fields["error"] = @json.to_json("disconnected")
      return @json.Json::object(fields)
    }
    session.reconnect() catch {
      _ => {
        fields["error"] = @json.to_json("reconnect_failed")
        return @json.Json::object(fields)
      }
    }
  }
  try {
    fields["values"] = @json.to_json(session.get_all_var_values_utf8(ups))
  } catch {
    @moonnut.NutError::Server(code) if code == "DATA-STALE" ||
      code == "DRIVER-NOT-CONNECTED" ||
      code == "UNKNOWN-UPS" => fields["error"] = @json.to_json(code)
    @async.TimeoutError if session.is_closed() =>
      fields["error"] = @json.to_json("read_timeout")
    @moonnut.NutError::UnexpectedEof =>
      fields["error"] = @json.to_json("transport_closed")
    @os_error.OSError(_) if session.is_closed() =>
      fields["error"] = @json.to_json("transport_closed")
    _ => fields["error"] = @json.to_json("read_failed")
  }
  @json.Json::object(fields)
}

///|
async fn monitor(
  clients : Array[@moonnut.Client],
  ups : String,
  stream~ : Bool,
  next_action~ : async () -> String?,
  emit~ : async (Json) -> Unit,
  start~ : async (Service) -> Unit = Service::connect,
) -> Unit {
  @async.with_task_group(group => {
    let inboxes : Array[@async.Queue[Bool]] = []
    let completed : @async.Queue[(Int32, Json)] = @async.Queue(
      kind=Blocking(clients.length()),
    )
    for index, client in clients {
      let inbox : @async.Queue[Bool] = @async.Queue(kind=Blocking(1))
      inboxes.push(inbox)
      group.spawn_bg(no_wait=true, () => {
        let service : Service = {
          client,
          session: None,
          unreported_connect_failure: false,
        }
        defer (if service.session is Some(session) { session.close() })
        start(service)
        for ;; {
          let retry = inbox.get()
          let sample = service.sample(ups, retry~)
          completed.put((index, sample))
        }
      })
    }
    let mut round = 0
    let mut first_line = true
    while next_action() is Some(action) {
      let line = if first_line {
        first_line = false
        match action.strip_prefix("\u{FEFF}") {
          Some(rest) if rest.is_empty() => continue
          Some(rest) => rest
          None => action[:]
        }
      } else {
        action[:]
      }
      let retry = match line.strip_suffix("\r").unwrap_or(line) {
        "poll" => false
        "retry" => true
        _ => fail("Expected poll or retry")
      }
      round += 1
      for inbox in inboxes {
        inbox.put(retry)
      }
      let samples : Array[Json] = Array::make(clients.length(), Json::null())
      for _ in clients {
        let (index, sample) = completed.get()
        if stream {
          emit({ "round": @json.to_json(round), "sample": sample })
        } else {
          samples[index] = sample
        }
      }
      if !stream {
        emit({ "round": @json.to_json(round), "samples": samples })
      }
    }
  })
}

///|
async fn main {
  let (port_a, port_b, ups, stream) = match @env.args()[1:] {
    [a, b, ups] => (a, b, ups, false)
    ["--stream", a, b, ups] => (a, b, ups, true)
    _ =>
      fail(
        "Usage: sample_services [--stream] LOOPBACK_PORT_A LOOPBACK_PORT_B UPS",
      )
  }
  let clients = [port_a, port_b].map(port => {
    @moonnut.Client::new(
      "127.0.0.1",
      port=@string.parse_int(port),
      security=Plaintext,
      connect_timeout_ms=1000,
    )
  })
  monitor(
    clients,
    ups,
    stream~,
    next_action=() => @stdio.stdin.read_until("\n"),
    emit=row => @stdio.stdout.write(row.stringify() + "\n"),
  )
}

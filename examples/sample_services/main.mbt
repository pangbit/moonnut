///|
priv struct Service {
  client : @moonnut.Client
  mut session : @moonnut.Session?
}

///|
async fn Service::connect(self : Service) -> Unit {
  self.session = Some(self.client.connect()) catch { _ => None }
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
    fields["error"] = @json.to_json("connect_failed")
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
    fields["values"] = @json.to_json(session.get_all_var_values_cpp(ups))
  } catch {
    @moonnut.NutError::UnexpectedEof =>
      fields["error"] = @json.to_json("transport_closed")
    @os_error.OSError(_) if session.is_closed() =>
      fields["error"] = @json.to_json("transport_closed")
    _ => fields["error"] = @json.to_json("read_failed")
  }
  @json.Json::object(fields)
}

///|
async fn main {
  guard @env.args()[1:] is [port_a, port_b, ups] else {
    fail("Usage: sample_services LOOPBACK_PORT_A LOOPBACK_PORT_B UPS")
  }
  let services : Array[Service] = []
  defer (for service in services {
    if service.session is Some(session) {
      session.close()
    }
  })
  for port in [port_a, port_b] {
    let client = @moonnut.Client::new(
      "127.0.0.1",
      port=@string.parse_int(port),
      security=Plaintext,
      connect_timeout_ms=1000,
    )
    let service : Service = { client, session: None, }
    services.push(service)
    service.connect()
  }
  let mut round = 0
  while @stdio.stdin.read_until("\n") is Some(action) {
    let retry = match action {
      "poll" => false
      "retry" => true
      _ => fail("Expected poll or retry")
    }
    round += 1
    let samples = []
    for service in services {
      samples.push(service.sample(ups, retry~))
    }
    let row : Json = { "round": @json.to_json(round), "samples": samples }
    @stdio.stdout.write(row.stringify() + "\n")
  }
}

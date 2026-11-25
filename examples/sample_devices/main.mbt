///|
async fn main {
  let (port, count, refresh) = match @env.args()[1:] {
    [port, count] => (port, count, false)
    ["--refresh", port, count] => (port, count, true)
    _ => fail("Usage: sample_devices [--refresh] LOOPBACK_PORT ROUNDS")
  }
  let rounds = @string.parse_int(count)
  guard rounds > 0 else { fail("expected a positive round count") }
  let client = @moonnut.Client::new(
    "127.0.0.1",
    port=@string.parse_int(port),
    security=Plaintext,
  )
  client.with_session(session => {
    let mut devices : Array[@moonnut.Ups] = []
    for index in 0..<rounds {
      if index == 0 || refresh {
        devices = session.list_ups_utf8()
      }
      for ups in devices {
        let record : Map[String, Json] = {
          "round": @json.to_json(index + 1),
          "ups": @json.to_json(ups.name),
        }
        try {
          let values = session.get_all_var_values_cpp(ups.name)
          record["values"] = @json.to_json(values)
        } catch {
          @moonnut.NutError::Server(code) if code == "DATA-STALE" ||
            code == "DRIVER-NOT-CONNECTED" ||
            (refresh && code == "UNKNOWN-UPS") =>
            record["error"] = @json.to_json(code)
          error => raise error
        }
        @stdio.stdout.write(@json.Json::object(record).stringify() + "\n")
      }
    }
  })
}

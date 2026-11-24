///|
async fn observe(session : @moonnut.Session, mode : String) -> @json.Json {
  let out : Map[String, @json.Json] = Map([])
  if mode == "objects" {
    let device = session.get_device_cpp("demo")
    let variable = device.get_variable("x")
    let command = device.get_command("x")
    out["before"] = @json.to_json(variable.get_value())
    session.close()
    out["valid_closed"] = @json.to_json([
      device.is_ok(),
      variable.is_ok(),
      command.is_ok(),
    ])
    out["closed_before"] = @json.to_json(session.is_closed())
    session.reconnect()
    out["connected_after"] = @json.to_json(!session.is_closed())
    out["after"] = @json.to_json(variable.get_value())
    out["var_desc"] = @json.to_json(variable.get_description())
    out["cmd_desc"] = @json.to_json(command.get_description())
    out["member_equal"] = @json.to_json(variable == device.get_variable("x"))
    out["device_equal"] = @json.to_json(
      device == session.get_device_cpp("demo"),
    )
  } else if mode == "repeat" {
    let states = [!session.is_closed()]
    let values = [session.get_var_values_cpp("demo", "x")]
    for _ in 0..<2 {
      session.close()
      states.push(!session.is_closed())
      session.reconnect()
      states.push(!session.is_closed())
      values.push(session.get_var_values_cpp("demo", "x"))
    }
    out["connected"] = @json.to_json(states)
    out["values"] = @json.to_json(values)
  } else {
    if mode == "eof" {
      let failed = try {
        ignore(session.get_var_values_cpp("demo", "x"))
        false
      } catch {
        _ => true
      }
      out["read_failed"] = @json.to_json(failed)
    } else {
      out["before"] = @json.to_json(session.get_var_values_cpp("demo", "x"))
      session.close()
    }
    out["closed_before"] = @json.to_json(session.is_closed())
    if mode == "refused" {
      let failed = try {
        session.reconnect()
        false
      } catch {
        _ => true
      }
      out["reconnect_failed"] = @json.to_json(failed)
      out["connected_after"] = @json.to_json(!session.is_closed())
    } else {
      session.reconnect()
      out["connected_after"] = @json.to_json(!session.is_closed())
      out["after"] = @json.to_json(session.get_var_values_cpp("demo", "x"))
    }
  }
  @json.Json::object(out)
}

///|
async fn main {
  let args = @env.args()
  guard args.length() == 3 || args.length() == 4 else {
    fail("expected PORT MODE [CA_PEM]")
  }
  let session = @moonnut.Client::new(
    if args.length() == 4 {
      "localhost"
    } else {
      "127.0.0.1"
    },
    port=@string.parse_int(args[1]),
    security=if args.length() == 4 {
      @moonnut.TlsCaFile(args[3])
    } else {
      @moonnut.Plaintext
    },
  ).connect()
  defer session.close()
  println(observe(session, args[2]).stringify())
}

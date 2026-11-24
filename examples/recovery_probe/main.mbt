///|
/// Read-only test adapter for a disposable loopback mock. Normalize the selected
/// public C++ error labels only; other local errors retain their distinct names.
fn failure(error : Error) -> @json.Json {
  let message = match error {
    @moonnut.NutError::NoDeviceData => "Invalid device"
    @moonnut.NutError::Protocol("invalid C++ LIST response")
    | @moonnut.NutError::Protocol("invalid C++ GET response") =>
      "Invalid response"
    @moonnut.NutError::Server(code) => code
    @moonnut.NutError::ConnectionClosed => "ConnectionClosed"
    _ => "Other local error"
  }
  @json.Json::object({ "error": @json.Json::string(message) })
}

///|
async fn main {
  let args = @env.args()
  guard args.length() >= 5 else {
    fail(
      "expected PORT FOLLOW_UPS FOLLOW_VARIABLE DEVICE... or PORT --list KIND UPS",
    )
  }
  let single = args[2] == "--list"
  guard !single || args.length() == 5 else {
    fail("expected PORT --list KIND UPS")
  }
  let session = @moonnut.Client::new(
    "127.0.0.1",
    port=@string.parse_int(args[1]),
    security=@moonnut.Plaintext,
  ).connect()
  defer session.close()
  let result = try {
    let values = if single {
      match args[3] {
        "UPS" => @json.to_json(session.get_ups_names_cpp())
        "VAR" => @json.to_json(session.get_var_names_cpp(args[4]))
        "RW" => @json.to_json(session.get_rw_var_names_cpp(args[4]))
        "CMD" => @json.to_json(session.get_command_names_cpp(args[4]))
        "MAP" => @json.to_json(session.get_all_var_values_cpp(args[4]))
        _ => fail("unknown list kind")
      }
    } else {
      @json.to_json(session.get_multi_ups_var_values_cpp(args[4:].to_owned()))
    }
    @json.Json::object({ "values": values })
  } catch {
    error => failure(error)
  }
  let connected = !session.is_closed()
  let follow : Array[@json.Json] = []
  for _ in 0..<2 {
    follow.push(
      try {
        let values = session.get_var_values_cpp(
          if single {
            "demo"
          } else {
            args[2]
          },
          if single {
            "ups.status"
          } else {
            args[3]
          },
        )
        @json.Json::object({ "values": @json.to_json(values) })
      } catch {
        error => failure(error)
      },
    )
  }
  let output : Map[String, @json.Json] = {
    "follow": @json.Json::array(follow),
    "connected_after_follow": @json.Json::boolean(!session.is_closed()),
  }
  output[if single { "list" } else { "aggregate" }] = result
  output[if single {
    "connected_after_list"
  } else {
    "connected_after_aggregate"
  }] = @json.Json::boolean(connected)
  println(@json.Json::object(output).stringify())
}

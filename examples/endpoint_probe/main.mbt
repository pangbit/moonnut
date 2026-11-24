///|
fn print_endpoint(ups : String, host : String, port : Int32) -> Unit {
  println(
    @json.Json::array([
      @json.Json::string("0"),
      @json.Json::string(ups),
      @json.Json::string(host),
      @json.Json::string(port.to_string()),
    ]).stringify(),
  )
}

///|
fn main raise {
  let args = @env.args()
  guard args.length() == 3 else { fail("expected name|addr VALUE") }
  if args[1] == "addr" {
    try {
      let endpoint = @moonnut.split_addr(args[2])
      print_endpoint("", endpoint.host, endpoint.port)
    } catch {
      _ => println("[\"-1\"]")
    }
  } else if args[1] == "name" {
    try {
      let endpoint = @moonnut.split_ups_name(args[2])
      print_endpoint(endpoint.name, endpoint.host, endpoint.port)
    } catch {
      _ => println("[\"-1\"]")
    }
  } else {
    fail("expected name|addr VALUE")
  }
}

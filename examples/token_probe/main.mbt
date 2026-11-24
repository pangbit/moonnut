///|
fn main raise {
  let args = @env.args()
  guard args.length() >= 3 else { fail("expected contains|add ...") }
  if args[1] == "contains" {
    guard args.length() == 4 else { fail("expected contains VALUE TOKEN") }
    println(@moonnut.str_contains_token(args[2], args[3]).to_int())
    return
  }
  guard args[1] == "add" && (args.length() == 5 || args.length() == 6) else {
    fail("expected add TARGET TOKEN CAPACITY [CALLBACK]")
  }
  let always_calls : Array[String] = []
  let unique_calls : Array[String] = []
  let addition = if args.length() == 6 {
    @moonnut.str_add_unique_token(
      args[2],
      args[3],
      capacity=@string.parse_int(args[4]),
      callback_always=(target, _capacity, token) => {
        always_calls.push(target + ":" + token)
        args[5] != "always" && args[5] != "both"
      },
      callback_unique=(target, _capacity, token) => {
        unique_calls.push(target + ":" + token)
        args[5] != "unique" && args[5] != "both"
      },
    )
  } else {
    @moonnut.str_add_unique_token(
      args[2],
      args[3],
      capacity=@string.parse_int(args[4]),
    )
  }
  println(
    @json.Json::array([
      @json.Json::string(addition.result.to_string()),
      @json.Json::string(addition.value),
      @json.Json::string(always_calls.length().to_string()),
      @json.Json::string(unique_calls.length().to_string()),
    ]).stringify(),
  )
}

///|
async fn main {
  let args = @env.args()
  guard args.length() == 4 else { fail("expected HOST PORT UPS") }
  let client = @moonnut.Client::new(
    args[1],
    port=@string.parse_int(args[2]),
    security=Plaintext,
  )
  let session = client.connect()
  defer session.close()
  let available = session.check_ups_available(args[3])
  let version = session.get_server_version()
  println(
    @json.Json::array([
      @json.Json::string(available.to_string()),
      @json.Json::string(version),
      @json.Json::string(session.is_closed().to_string()),
    ]).stringify(),
  )
}

///|
/// TryTls follows the NUT 2.8.4 CLI default: try unverified TLS and continue
/// in plaintext if STARTTLS is refused. Tls/TlsCaFile require verified TLS.
pub(all) enum Security {
  TryTls
  TlsUnverified
  Tls
  TlsCaFile(String)
  Plaintext
}

///|
/// Connection configuration. Direct read methods use fresh connections;
/// connect/with_session provide an explicit persistent Session.
pub struct Client {
  priv host : String
  priv port : Int32
  priv security : Security
  priv username : String?
  priv password : String?
  priv mut cpp_timeout_seconds : Int64
  priv timeout_ms : Int32?
  priv connect_timeout_ms : Int32
  priv read_timeout_ms : Int32
  priv max_line_bytes : Int32
  priv max_rows : Int32
  priv max_response_bytes : Int32
}

///|
fn check_host_port(host : String, port : Int32) -> Unit raise NutError {
  if host.is_empty() || port < 1 || port > 65535 {
    raise InvalidArgument("invalid host or port")
  }
}

///|
/// Optional timeout_ms caps the whole operation. By default, connection has a
/// 10-second timeout and each transport read has a 5-second timeout (NUT CLI values).
/// A zero connect timeout selects a blocking connection, as NUT -W 0 does.
/// NUT may accept USERNAME/PASSWORD without validating them until a privileged
/// command. A successful read does not prove that credentials are correct.
pub fn Client::new(
  host : String,
  port~ : Int32 = 3493,
  security~ : Security = TryTls,
  username? : String,
  password? : String,
  timeout_ms? : Int32,
  connect_timeout_ms~ : Int32 = 10000,
  read_timeout_ms~ : Int32 = 5000,
  max_line_bytes~ : Int32 = 65536,
  max_rows~ : Int32 = 4096,
  max_response_bytes~ : Int32 = 4194304,
) -> Client raise NutError {
  check_host_port(host, port)
  if timeout_ms is Some(value) && value <= 0 {
    raise InvalidArgument("invalid operation timeout")
  }
  if connect_timeout_ms < 0 ||
    read_timeout_ms <= 0 ||
    max_line_bytes < 16 ||
    max_line_bytes > 1048576 ||
    max_rows < 1 ||
    max_rows > 65536 ||
    max_response_bytes < max_line_bytes ||
    max_response_bytes > 67108864 {
    raise InvalidArgument("invalid resource limits")
  }
  ignore(quote_argument(host))
  match (username, password) {
    (Some(u), Some(p)) => {
      ignore(quote_argument(u))
      ignore(quote_argument(p))
      if u.is_empty() {
        raise InvalidArgument("username must not be empty")
      }
    }
    (None, None) => ()
    _ =>
      raise InvalidArgument("username and password must be supplied together")
  }
  {
    host,
    port,
    security,
    username,
    password,
    cpp_timeout_seconds: 0L,
    timeout_ms,
    connect_timeout_ms,
    read_timeout_ms,
    max_line_bytes,
    max_rows,
    max_response_bytes,
  }
}

///|
/// Return the configured host spelling and port without opening a connection.
pub fn Client::get_endpoint(self : Client) -> HostEndpoint {
  { host: self.host, port: self.port, }
}

///|
/// Read the NUT 2.8.4 TcpClient timeout setting in signed seconds (default 0).
pub fn Client::get_timeout_cpp(self : Client) -> Int64 {
  self.cpp_timeout_seconds
}

///|
/// Set the C++ compatibility value copied into each new Session. Negative
/// values round-trip verbatim. The millisecond Client options govern IO.
pub fn Client::set_timeout_cpp(self : Client, seconds : Int64) -> Unit {
  self.cpp_timeout_seconds = seconds
}

///|
/// Open a persistent connection and submit any configured credentials.
/// Receiving OK does not establish their validity or grant LOGIN permission.
pub async fn Client::connect(self : Client) -> Session {
  let reconnect_client = { ..self, username: None, password: None, }
  with_optional_timeout(self.timeout_ms, () => {
    let tcp = with_optional_timeout(
      if self.connect_timeout_ms == 0 {
        None
      } else {
        Some(self.connect_timeout_ms)
      },
      () => @socket.Tcp::connect_to_host(self.host, port=self.port),
    )
    let session : Session = {
      tcp,
      reconnect_client,
      mutex: @async.Mutex(),
      closed: false,
      timeout_ms: self.timeout_ms,
      max_rows: self.max_rows,
      transport: Clear(tcp),
      pending: b"",
      offset: 0,
      received: 0,
      max_response_bytes: self.max_response_bytes,
      max_line_bytes: self.max_line_bytes,
      read_timeout_ms: self.read_timeout_ms,
    }
    let mut ready = false
    defer (if !ready { session.close() })
    match self.security {
      Plaintext => ()
      _ => {
        session.write("STARTTLS")
        let reply = session.raw_line(handshake=true)
        if reply.has_prefix("OK STARTTLS") {
          let trust = match self.security {
            TryTls | TlsUnverified => @tls.NoVerification
            TlsCaFile(path) => @tls.CustomPemFile(path)
            _ => @tls.SystemRoot
          }
          let tls = @async.with_timeout(self.read_timeout_ms, () => {
            @tls.Tls::client(tcp, host=self.host, trust~)
          })
          session.transport = Secure(tls)
        } else if !(self.security is TryTls) {
          expect(parse_line(reply), ["OK", "STARTTLS"])
        }
      }
    }
    match (self.username, self.password) {
      (Some(user), Some(pass)) => {
        session.set_username(user)
        session.set_password(pass)
      }
      _ => ()
    }
    ready = true
    session
  })
}

///|
/// Close the connection on return, error or cancellation. No implicit LOGIN,
/// reconnection or replay. timeout_ms, if supplied, caps the whole callback.
pub async fn[T] Client::with_session(
  self : Client,
  run : async (Session) -> T,
) -> T {
  with_optional_timeout(self.timeout_ms, () => {
    let session = self.connect()
    defer session.close()
    run(session)
  })
}

///|
pub async fn Client::list_ups(self : Client) -> Array[Ups] {
  self.with_session(session => session.list_ups())
}

///|
/// Discover UPS names and UTF-8 descriptions on one fresh connection.
pub async fn Client::list_ups_utf8(self : Client) -> Array[Ups] {
  self.with_session(session => session.list_ups_utf8())
}

///|
/// Return UPS names in discovery order using a single connection and LIST.
pub async fn Client::get_ups_names(self : Client) -> Array[String] {
  self.with_session(session => session.get_ups_names())
}

///|
pub async fn Client::list_vars(self : Client, ups : String) -> Array[Variable] {
  ignore(quote_argument(ups))
  self.with_session(session => session.list_vars(ups))
}

///|
/// Read an ordered UTF-8 variable listing on one fresh connection.
pub async fn Client::list_vars_utf8(
  self : Client,
  ups : String,
) -> Array[Variable] {
  ignore(quote_argument(ups))
  self.with_session(session => session.list_vars_utf8(ups))
}

///|
/// Read the scalar variables of one UPS on a fresh connection.
pub async fn Client::get_ups_vars(
  self : Client,
  ups : String,
) -> Map[String, String] {
  ignore(quote_argument(ups))
  self.with_session(session => session.get_ups_vars(ups))
}

///|
/// Read a UTF-8 variable-to-values map with NUT escaping on one connection.
pub async fn Client::get_all_var_values_utf8(
  self : Client,
  ups : String,
) -> Map[String, Array[String]] {
  ignore(quote_argument(ups))
  self.with_session(session => session.get_all_var_values_utf8(ups))
}

///|
/// Read all variables and their value arrays on one fresh connection.
/// See Session::get_all_var_values for map and complete-list semantics.
/// Validate the UPS argument before connecting; normal completion closes locally.
///
/// ```mbt nocheck
/// let client = Client::new("ups.example.invalid", security=Tls)
///
/// let values = client.get_all_var_values("demo")
/// ```
pub async fn Client::get_all_var_values(
  self : Client,
  ups : String,
) -> Map[String, Array[String]] {
  ignore(quote_argument(ups))
  self.with_session(session => session.get_all_var_values(ups))
}

///|
/// Read a complete single-UPS map using the explicit C++ LIST path on a fresh
/// connection. Validate the raw UPS name before connecting; normal completion
/// closes locally. See Session::get_all_var_values_cpp for values and limits.
///
/// ```mbt nocheck
/// let values = client.get_all_var_values_cpp("primary")
/// ```
pub async fn Client::get_all_var_values_cpp(
  self : Client,
  ups : String,
) -> Map[String, Array[String]] {
  ignore(cpp_get_request("VAR", ups))
  self.with_session(session => session.get_all_var_values_cpp(ups))
}

///|
/// Read selected UPS devices in one pipelined connection. An empty selection
/// returns an empty map without connecting; validate all names before connecting.
/// See Session::get_multi_ups_var_values for omissions and error semantics.
///
/// ```mbt nocheck
/// let client = Client::new("ups.example.invalid", security=Tls)
///
/// let values = client.get_multi_ups_var_values(["backup", "primary"])
/// ```
pub async fn Client::get_multi_ups_var_values(
  self : Client,
  devices : Array[String],
) -> Map[String, Map[String, Array[String]]] {
  let names = devices.copy()
  for name in names {
    ignore(quote_argument(name))
  }
  if names.is_empty() {
    return Map([])
  }
  self.with_session(session => session.get_multi_ups_var_values(names))
}

///|
/// Read ordered per-device outcomes. Empty selections perform no network IO.
pub async fn Client::read_device_snapshots(
  self : Client,
  devices : Array[String],
) -> Array[DeviceSnapshot] {
  let queries = snapshot_queries(devices)
  if queries.is_empty() {
    return []
  }
  self.with_session(session => session.read_snapshot_queries(queries))
}

///|
/// Read selected UPS maps on one fresh connection using the explicit C++
/// pipeline. Empty input stays offline; validate all raw names before connecting.
/// See Session::get_multi_ups_var_values_cpp for ordering and error boundaries.
///
/// ```mbt nocheck
/// let values = client.get_multi_ups_var_values_cpp(["backup", "primary"])
/// ```
pub async fn Client::get_multi_ups_var_values_cpp(
  self : Client,
  devices : Array[String],
) -> Map[String, Map[String, Array[String]]] {
  let names = devices.copy()
  for name in names {
    ignore(quote_argument(name))
  }
  if names.is_empty() {
    return Map([])
  }
  self.with_session(session => session.get_multi_ups_var_values_cpp(names))
}

///|
/// Read a single variable using the explicit C++ wire/value path. This leaves
/// get_var_values and the generic GET API on their existing C profile. Validate
/// names before connecting; see Session::get_var_values_cpp for remaining limits.
///
/// ```mbt nocheck
/// let client = Client::new("ups.example.invalid", security=Tls)
///
/// let values = client.get_var_values_cpp("demo", "ups.model")
/// ```
pub async fn Client::get_var_values_cpp(
  self : Client,
  ups : String,
  name : String,
) -> Array[String] {
  ignore(cpp_var_request(ups, name))
  self.with_session(session => session.get_var_values_cpp(ups, name))
}

///|
/// Read the C++ UPS name set on a fresh connection, as a sorted unique array.
/// See Session::get_ups_names_cpp for frame, word and remaining cleanup limits.
///
/// ```mbt nocheck
/// let names = client.get_ups_names_cpp()
/// ```
pub async fn Client::get_ups_names_cpp(self : Client) -> Array[String] {
  self.with_session(session => session.get_ups_names_cpp())
}

///|
/// Read the registered address set for one UPS on a fresh connection.
pub async fn Client::get_device_clients_cpp(
  self : Client,
  ups : String,
) -> Array[String] {
  ignore(cpp_get_request("CLIENT", ups))
  self.with_session(session => session.get_device_clients_cpp(ups))
}

///|
/// Read all nonempty UPS client address sets on a single fresh connection.
pub async fn Client::list_device_clients_cpp(
  self : Client,
) -> Map[String, Array[String]] {
  self.with_session(session => session.list_device_clients_cpp())
}

///|
/// Read all C++ variable names on a fresh connection. Validate before connecting.
///
/// ```mbt nocheck
/// let names = client.get_var_names_cpp("primary")
/// ```
pub async fn Client::get_var_names_cpp(
  self : Client,
  ups : String,
) -> Array[String] {
  ignore(cpp_get_request("VAR", ups))
  self.with_session(session => session.get_var_names_cpp(ups))
}

///|
/// Read C++ writable variable names without writing or checking SET permission.
///
/// ```mbt nocheck
/// let names = client.get_rw_var_names_cpp("primary")
/// ```
pub async fn Client::get_rw_var_names_cpp(
  self : Client,
  ups : String,
) -> Array[String] {
  ignore(cpp_get_request("RW", ups))
  self.with_session(session => session.get_rw_var_names_cpp(ups))
}

///|
/// Read C++ command names on a fresh connection, without executing commands.
///
/// ```mbt nocheck
/// let names = client.get_command_names_cpp("primary")
/// ```
pub async fn Client::get_command_names_cpp(
  self : Client,
  ups : String,
) -> Array[String] {
  ignore(cpp_get_request("CMD", ups))
  self.with_session(session => session.get_command_names_cpp(ups))
}

///|
/// Read a UPS description using the explicit C++ GET path on a fresh connection.
/// Validate the raw name before connecting. Existing C getters keep their profile.
///
/// ```mbt nocheck
/// let description = client.get_ups_description_cpp("primary")
/// ```
pub async fn Client::get_ups_description_cpp(
  self : Client,
  ups : String,
) -> String {
  ignore(cpp_get_request("UPSDESC", ups))
  self.with_session(session => session.get_ups_description_cpp(ups))
}

///|
/// Read a variable description like C++ getDeviceVariableDescription.
///
/// ```mbt nocheck
/// let description = client.get_var_description_cpp("primary", "ups.model")
/// ```
pub async fn Client::get_var_description_cpp(
  self : Client,
  ups : String,
  name : String,
) -> String {
  ignore(cpp_get_request("DESC", ups + " " + name))
  self.with_session(session => session.get_var_description_cpp(ups, name))
}

///|
/// Read a command description like C++ getDeviceCommandDescription, without
/// executing any command. See Session::get_command_description_cpp.
///
/// ```mbt nocheck
/// let description = client.get_command_description_cpp(
///   "primary", "test.battery.start",
/// )
/// ```
pub async fn Client::get_command_description_cpp(
  self : Client,
  ups : String,
  command : String,
) -> String {
  ignore(cpp_get_request("CMDDESC", ups + " " + command))
  self.with_session(session => session.get_command_description_cpp(ups, command))
}

///|
pub async fn Client::get_var(
  self : Client,
  ups : String,
  name : String,
) -> String {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_var(ups, name))
}

///|
/// Read one UTF-8 variable value on a fresh connection.
pub async fn Client::get_var_utf8(
  self : Client,
  ups : String,
  name : String,
) -> String {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_var_utf8(ups, name))
}

///|
/// Read an optional variable without a separate discovery request.
pub async fn Client::get_optional_var(
  self : Client,
  ups : String,
  name : String,
) -> String? {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_optional_var(ups, name))
}

///|
/// Generic GET on a fresh connection; return the full parsed reply as in
/// Session::get. Validate the query before connecting, then close on return.
///
/// ```mbt nocheck
/// let client = Client::new("ups.example.invalid", security=Tls)
///
/// let reply = client.get(["TYPE", "demo", "ups.model"])
/// ```
pub async fn Client::get(self : Client, query : Array[String]) -> Array[String] {
  ignore(get_command(query))
  self.with_session(session => session.get(query))
}

///|
/// Read all values of one variable on a fresh connection, as in
/// Session::get_var_values. Values remain strings, including empty values.
///
/// ```mbt nocheck
/// let client = Client::new("ups.example.invalid", security=Tls)
///
/// let values = client.get_var_values("demo", "ups.status")
/// ```
pub async fn Client::get_var_values(
  self : Client,
  ups : String,
  name : String,
) -> Array[String] {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_var_values(ups, name))
}

///|
pub async fn Client::get_ups_description(self : Client, ups : String) -> String {
  ignore(quote_argument(ups))
  self.with_session(session => session.get_ups_description(ups))
}

///|
/// Read the UTF-8 description of one named UPS on a fresh connection.
pub async fn Client::get_ups_description_utf8(
  self : Client,
  ups : String,
) -> String {
  ignore(quote_argument(ups))
  self.with_session(session => session.get_ups_description_utf8(ups))
}

///|
pub async fn Client::get_var_description(
  self : Client,
  ups : String,
  name : String,
) -> String {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_var_description(ups, name))
}

///|
/// Read a UTF-8 variable description on a fresh connection.
pub async fn Client::get_var_description_utf8(
  self : Client,
  ups : String,
  name : String,
) -> String {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_var_description_utf8(ups, name))
}

///|
pub async fn Client::get_var_type(
  self : Client,
  ups : String,
  name : String,
) -> Array[String] {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_var_type(ups, name))
}

///|
pub async fn Client::list_rw(self : Client, ups : String) -> Array[Variable] {
  ignore(quote_argument(ups))
  self.with_session(session => session.list_rw(ups))
}

///|
/// Read current UTF-8 values for writable variables on a fresh connection.
pub async fn Client::list_rw_utf8(
  self : Client,
  ups : String,
) -> Array[Variable] {
  ignore(quote_argument(ups))
  self.with_session(session => session.list_rw_utf8(ups))
}

///|
pub async fn Client::list_enum(
  self : Client,
  ups : String,
  name : String,
) -> Array[String] {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.list_enum(ups, name))
}

///|
/// Read UTF-8 enum choices on a fresh connection.
pub async fn Client::list_enum_utf8(
  self : Client,
  ups : String,
  name : String,
) -> Array[String] {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.list_enum_utf8(ups, name))
}

///|
/// Read a variable's current value and advertised options on one connection.
pub async fn Client::get_variable_options(
  self : Client,
  ups : String,
  name : String,
) -> VariableOptions {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.get_variable_options(ups, name))
}

///|
/// Visit complete variable option records in discovery order on one connection.
pub async fn Client::for_each_rw_variable(
  self : Client,
  ups : String,
  visit : async (String, VariableOptions) -> Unit,
) -> Unit {
  ignore(quote_argument(ups))
  self.with_session(session => session.for_each_rw_variable(ups, visit))
}

///|
pub async fn Client::list_range(
  self : Client,
  ups : String,
  name : String,
) -> Array[VariableRange] {
  ignore(quote_argument(ups))
  ignore(quote_argument(name))
  self.with_session(session => session.list_range(ups, name))
}

///|
pub async fn Client::list_commands(
  self : Client,
  ups : String,
) -> Array[String] {
  ignore(quote_argument(ups))
  self.with_session(session => session.list_commands(ups))
}

///|
/// Open one session to read command names and descriptions for a UPS.
pub async fn Client::list_command_descriptions(
  self : Client,
  ups : String,
) -> Map[String, String] {
  ignore(quote_argument(ups))
  self.with_session(session => session.list_command_descriptions(ups))
}

///|
pub async fn Client::get_command_description(
  self : Client,
  ups : String,
  command : String,
) -> String {
  ignore(quote_argument(ups))
  ignore(quote_argument(command))
  self.with_session(session => session.get_command_description(ups, command))
}

///|
pub async fn Client::get_num_logins(self : Client, ups : String) -> Int32 {
  ignore(quote_argument(ups))
  self.with_session(session => session.get_num_logins(ups))
}

///|
pub async fn Client::list_clients(self : Client, ups : String) -> Array[String] {
  ignore(quote_argument(ups))
  self.with_session(session => session.list_clients(ups))
}

///|
/// Discover devices and read their registered client addresses on one connection.
pub async fn Client::list_all_clients(
  self : Client,
) -> Map[String, Array[String]] {
  self.with_session(session => session.list_all_clients())
}

///|
pub async fn Client::get_server_version(self : Client) -> String {
  self.with_session(session => session.get_server_version())
}

///|
pub async fn Client::get_net_version(self : Client) -> String {
  self.with_session(session => session.get_net_version())
}

///|
pub async fn Client::get_protocol_version(self : Client) -> String {
  self.with_session(session => session.get_protocol_version())
}

///|
pub async fn Client::get_help(self : Client) -> String {
  self.with_session(session => session.get_help())
}

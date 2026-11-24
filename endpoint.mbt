///|
#derive(Eq, @debug.Debug)
pub(all) struct HostEndpoint {
  host : String
  port : Int32
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct UpsEndpoint {
  name : String
  host : String
  port : Int32
}

///|
pub extend HostEndpoint with Eq::{equal, not_equal}

///|
pub extend HostEndpoint with @debug.Debug::{to_repr}

///|
pub extend UpsEndpoint with Eq::{equal, not_equal}

///|
pub extend UpsEndpoint with @debug.Debug::{to_repr}

///|
fn invalid_address(message : String) -> NutError {
  InvalidArgument(message)
}

///|
fn parse_port(value : String) -> Int32 raise NutError {
  let chars = value.to_array()
  let mut index = 0
  while index < chars.length() &&
        [' ', '\t', '\n', '\r', '\u000b', '\u000c'].contains(chars[index]) {
    index += 1
  }
  let mut negative = false
  if index < chars.length() && (chars[index] == '+' || chars[index] == '-') {
    negative = chars[index] == '-'
    index += 1
  }
  if index >= chars.length() || chars[index] < '0' || chars[index] > '9' {
    raise invalid_address("invalid port")
  }
  let mut port = 0
  while index < chars.length() && chars[index] >= '0' && chars[index] <= '9' {
    port = port * 10 + (chars[index].to_int() - '0'.to_int())
    if port > 65535 {
      raise invalid_address("invalid port")
    }
    index += 1
  }
  if negative || port < 1 {
    raise invalid_address("invalid port")
  }
  port
}

///|
/// Split hostname[:port], preserving NUT's default port and selected parsing rules.
///
/// ```mbt check
/// test "split host address" {
///   assert_eq(@moonnut.split_addr("[::1]:3494"), { host: "::1", port: 3494, })
///   assert_eq(@moonnut.split_addr("example.org"), {
///     host: "example.org",
///     port: 3493,
///   })
/// }
/// ```
pub fn split_addr(value : String) -> HostEndpoint raise NutError {
  if value.is_empty() {
    raise invalid_address("empty host address")
  }
  if value.has_prefix("[") {
    guard value.find("]") is Some(end) else {
      raise invalid_address("missing closing bracket")
    }
    if end == 1 {
      raise invalid_address("empty bracketed host")
    }
    let host = value[1:end].to_owned()
    let suffix = value[end + 1:]
    if !suffix.has_prefix(":") {
      return { host, port: 3493, }
    }
    return { host, port: parse_port(suffix[1:].to_owned()), }
  }
  match value.find(":") {
    None => { host: value, port: 3493, }
    Some(index) => {
      let fields : Array[String] = value
        .split(":")
        .filter(field => !field.is_empty())
        .map(field => field.to_owned())
        .to_array()
      if fields.is_empty() {
        raise invalid_address("empty host address")
      }
      { host: fields[0], port: parse_port(value[index + 1:].to_owned()), }
    }
  }
}

///|
/// Split upsname[@hostname[:port]] with localhost:3493 defaults.
///
/// ```mbt check
/// test "split UPS name" {
///   assert_eq(@moonnut.split_ups_name("demo"), {
///     name: "demo",
///     host: "localhost",
///     port: 3493,
///   })
/// }
/// ```
pub fn split_ups_name(value : String) -> UpsEndpoint raise NutError {
  if value.is_empty() || value.has_prefix("@") {
    raise invalid_address("invalid UPS definition")
  }
  match value.split_once("@") {
    None =>
      if value.contains(":") {
        raise invalid_address("port specified without a hostname")
      } else {
        { name: value, host: "localhost", port: 3493, }
      }
    Some((name, address)) => {
      if address.is_empty() {
        raise invalid_address("empty host address")
      }
      let endpoint = split_addr(address.to_owned())
      { name: name.to_owned(), host: endpoint.host, port: endpoint.port, }
    }
  }
}

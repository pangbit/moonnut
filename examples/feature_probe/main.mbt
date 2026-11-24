///|
fn status_name(status : @moonnut.TrackingStatus) -> String {
  match status {
    Pending => "PENDING"
    Success => "SUCCESS"
    Unknown => "UNKNOWN"
    InvalidArgument => "INVALID_ARGUMENT"
    Failed => "FAILURE"
  }
}

///|
async fn observe(
  session : @moonnut.Session,
  mode : String,
  key : String,
) -> @json.Json {
  if mode == "features" {
    let disabled_supported = session.has_feature_cpp("TRACKING")
    let enabled_supported = session.has_feature_cpp("TRACKING")
    let enabled = session.is_feature_enabled_cpp("TRACKING")
    let disabled = session.is_feature_enabled_cpp("TRACKING")
    return {
      "disabled_supported": @json.to_json(disabled_supported),
      "enabled_supported": @json.to_json(enabled_supported),
      "enabled": @json.to_json(enabled),
      "disabled": @json.to_json(disabled),
    }
  }
  if mode == "closed" {
    session.close()
    let supported = session.has_feature_cpp("TRACKING")
    let empty = status_name(session.get_tracking_status_cpp(""))
    let state_failed = try {
      ignore(session.is_feature_enabled_cpp("TRACKING"))
      false
    } catch {
      _ => true
    }
    let nonempty_failed = try {
      ignore(session.get_tracking_status_cpp("fixture-id"))
      false
    } catch {
      _ => true
    }
    return {
      "supported": @json.to_json(supported),
      "empty": @json.to_json(empty),
      "state_failed": @json.to_json(state_failed),
      "nonempty_failed": @json.to_json(nonempty_failed),
    }
  }
  if mode == "tracking-sequence" {
    let results = [status_name(session.get_tracking_status_cpp(""))]
    for _ in 0..<9 {
      results.push(status_name(session.get_tracking_status_cpp("fixture-id")))
    }
    results.push(status_name(session.get_tracking_status_cpp("")))
    return @json.to_json(results)
  }
  if mode == "tracking" {
    return {
      "status": @json.to_json(status_name(session.get_tracking_status_cpp(key))),
    }
  }
  if mode == "has" {
    return { "supported": @json.to_json(session.has_feature_cpp(key)) }
  }
  { "enabled": @json.to_json(session.is_feature_enabled_cpp(key)) } catch {
    error => {
      let message = match error {
        @moonnut.NutError::Server(code) => code
        @moonnut.NutError::Protocol(message) => message
        _ => error.to_string()
      }
      { "error": @json.to_json(message) }
    }
  }
}

///|
async fn main {
  let args = @env.args()
  guard args.length() == 4 else { fail("expected PORT MODE KEY") }
  let session = @moonnut.Client::new(
    "127.0.0.1",
    port=@string.parse_int(args[1]),
    security=@moonnut.Plaintext,
  ).connect()
  defer session.close()
  println(observe(session, args[2], args[3]).stringify())
}

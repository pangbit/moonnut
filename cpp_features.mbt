///|
/// Read a feature's state like NUT 2.8.4 C++ isFeatureEnabled. This sends only
/// GET, accepts exact ON/OFF, and never enables/disables a feature. The feature
/// name is raw after the existing control-character validation. Unknown states
/// and canonical server errors raise; a consumed reply keeps the stream open.
///
/// ```mbt nocheck
/// let enabled = session.is_feature_enabled_cpp("TRACKING")
/// ```
pub async fn Session::is_feature_enabled_cpp(
  self : Session,
  feature : String,
) -> Bool {
  ignore(quote_argument(feature))
  self.cpp_query("GET " + feature, reply => {
    cpp_check_error(reply)
    if reply == b"ON" {
      true
    } else if reply == b"OFF" {
      false
    } else {
      raise Protocol("Unknown feature result " + cpp_utf8(reply))
    }
  })
}

///|
/// Probe by reading the feature state, like C++ hasFeature. ON and OFF both
/// mean supported. Any query error returns false, including connection errors;
/// false alone does not prove lack of server support. Async cancellation still
/// propagates, and incomplete-request cleanup follows the existing policy.
///
/// ```mbt nocheck
/// if session.has_feature_cpp("TRACKING") {
///   let enabled = session.is_feature_enabled_cpp("TRACKING")
/// }
/// ```
pub async fn Session::has_feature_cpp(self : Session, feature : String) -> Bool {
  try {
    ignore(self.is_feature_enabled_cpp(feature))
    true
  } catch {
    _ => false
  }
}

///|
/// Read a synthetic/existing tracking ID like C++ getTrackingResult, without
/// submitting a task or enabling tracking. An empty ID is Success without IO,
/// even on a closed Session. Nonempty IDs are raw after control validation.
/// PENDING, SUCCESS, ERR UNKNOWN and ERR INVALID-ARGUMENT map exactly; every
/// other complete line is Failed, including other ERR and an empty line.
/// Transport errors still raise; this is separate from get_tracking_status.
///
/// ```mbt nocheck
/// let status = session.get_tracking_status_cpp(existing_id)
/// ```
pub async fn Session::get_tracking_status_cpp(
  self : Session,
  id : String,
) -> TrackingStatus {
  if id.is_empty() {
    return Success
  }
  ignore(quote_argument(id))
  self.cpp_query("GET TRACKING " + id, reply => {
    if reply == b"PENDING" {
      Pending
    } else if reply == b"SUCCESS" {
      Success
    } else if reply == b"ERR UNKNOWN" {
      Unknown
    } else if reply == b"ERR INVALID-ARGUMENT" {
      TrackingStatus::InvalidArgument
    } else {
      Failed
    }
  })
}

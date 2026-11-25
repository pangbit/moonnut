///|
/// A read-only NUT C++ Device handle bound to one persistent Session.
/// Discovery creates these handles; a missing device has no session and an
/// empty name. Like Device::isOk, is_ok checks binding/name, not socket health.
/// The handle holds a MoonBit reference, not the reference's non-owning pointer;
/// close the Session explicitly. Dropping a handle does not close or LOGOUT.
/// Child objects keep this handle; device control methods are not provided.
pub struct CppDevice {
  priv session : Session?
  priv name : String
  // Child equality uses this particular Device handle, not Device value equality.
  priv identity : @ref.Ref[Unit]
}

///|
/// Check membership in one complete C++ LIST UPS result, with exact spelling.
/// No discovery cache is retained. Errors propagate with the existing C++
/// LIST cursor/cleanup policy.
///
/// ```mbt nocheck
/// let exists = session.has_device_cpp("primary")
/// ```
pub async fn Session::has_device_cpp(self : Session, name : String) -> Bool {
  self.get_ups_names_cpp().contains(name)
}

///|
/// Find a Device like TcpClient::getDevice, using one raw-name GET UPSDESC,
/// unlike the base Client's LIST-based lookup. Only UNKNOWN-UPS returns an
/// invalid empty handle; other errors propagate. No first description value is
/// required, and the probe result is not cached. The result keeps this Session.
///
/// ```mbt nocheck
/// let device = session.get_device_cpp("primary")
/// if device.is_ok() {
///   let values = device.get_var_values("ups.status")
/// }
/// ```
pub async fn Session::get_device_cpp(
  self : Session,
  name : String,
) -> CppDevice {
  try self.cpp_get(cpp_get_request("UPSDESC", name)) catch {
    Server("UNKNOWN-UPS") =>
      return { session: None, name: "", identity: { val: (), }, }
    error => raise error
  } noraise {
    _ => ()
  }
  { session: Some(self), name, identity: { val: (), }, }
}

///|
/// Discover C++ Device handles with one LIST UPS. The array follows the
/// reference set's unique UTF-8 byte name order, excluding empty names. No
/// extra lookup per device is made and no description/value is cached.
///
/// ```mbt nocheck
/// let devices = session.get_devices_cpp()
/// ```
pub async fn Session::get_devices_cpp(self : Session) -> Array[CppDevice] {
  self
  .get_ups_names_cpp()
  .map(name => { session: Some(self), name, identity: { val: (), }, })
}

///|
/// The original discovery spelling, or an empty string for a missing device.
pub fn CppDevice::get_name(self : CppDevice) -> String {
  self.name
}

///|
/// The bound persistent connection, mapping Device::getClient. Missing devices
/// have None. A closed Session is still bound; no network query is performed.
pub fn CppDevice::get_session(self : CppDevice) -> Session? {
  self.session
}

///|
/// Binding/name validity only. This stays true after the bound Session closes,
/// just as the reference does not use isConnected to implement Device::isOk.
pub fn CppDevice::is_ok(self : CppDevice) -> Bool {
  self.session is Some(_) && !self.name.is_empty()
}

///|
/// Device equality includes the bound Session's identity and exact name, like
/// the reference client pointer plus name. Missing empty handles compare equal.
pub impl Eq for CppDevice with fn equal(self, other) {
  let same_session = match (self.session, other.session) {
    (Some(a), Some(b)) => physical_equal(a, b)
    (None, None) => true
    _ => false
  }
  self.name == other.name && same_session
}

///|
pub extend CppDevice with Eq::{equal, not_equal}

///|
/// The device name is immutable even when the bound session reconnects.
pub impl Hash for CppDevice with fn hash_combine(self, hasher) {
  hasher.combine_string(self.name)
}

///|
pub extend CppDevice with Hash::{hash, hash_combine}

///|
fn CppDevice::require_session(self : CppDevice) -> Session raise NutError {
  match self.session {
    Some(session) if !self.name.is_empty() => session
    _ => raise InvalidDevice
  }
}

///|
/// Delegate to the bound C++ UPS-description getter; invalid handles raise
/// InvalidDevice locally. All direct reads use the same connection and the
/// existing C++ encoding, values, errors, limits and cleanup rules.
///
/// ```mbt nocheck
/// let description = device.get_description()
/// ```
pub async fn CppDevice::get_description(self : CppDevice) -> String {
  self.require_session().get_ups_description_cpp(self.name)
}

///|
/// List the sorted, unique client addresses registered with this device.
pub async fn CppDevice::get_clients(self : CppDevice) -> Array[String] {
  self.require_session().get_device_clients_cpp(self.name)
}

///|
/// Read the server's login count for this device.
pub async fn CppDevice::get_num_logins(self : CppDevice) -> Int32 {
  self.require_session().get_num_logins(self.name)
}

///|
/// Read one variable's complete ordered value array, without a fresh lookup.
///
/// ```mbt nocheck
/// let values = device.get_var_values("ups.status")
/// ```
pub async fn CppDevice::get_var_values(
  self : CppDevice,
  name : String,
) -> Array[String] {
  self.require_session().get_var_values_cpp(self.name, name)
}

///|
/// Read all variable value arrays via the existing single C++ LIST map.
/// Map key iteration remains unspecified; no atomic snapshot is implied.
///
/// ```mbt nocheck
/// let values = device.get_all_var_values()
/// ```
pub async fn CppDevice::get_all_var_values(
  self : CppDevice,
) -> Map[String, Array[String]] {
  self.require_session().get_all_var_values_cpp(self.name)
}

///|
/// Read the existing sorted unique C++ variable-name set for this device.
///
/// ```mbt nocheck
/// let names = device.get_var_names()
/// ```
pub async fn CppDevice::get_var_names(self : CppDevice) -> Array[String] {
  self.require_session().get_var_names_cpp(self.name)
}

///|
/// Read writable variable names, without setting values or checking permission.
///
/// ```mbt nocheck
/// let names = device.get_rw_var_names()
/// ```
pub async fn CppDevice::get_rw_var_names(self : CppDevice) -> Array[String] {
  self.require_session().get_rw_var_names_cpp(self.name)
}

///|
/// Read command names without executing commands.
///
/// ```mbt nocheck
/// let names = device.get_command_names()
/// ```
pub async fn CppDevice::get_command_names(self : CppDevice) -> Array[String] {
  self.require_session().get_command_names_cpp(self.name)
}

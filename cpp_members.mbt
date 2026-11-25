///|
/// A read-only C++ Variable handle. The parent is this particular CppDevice
/// handle, retained by a strong reference. Validity checks parent/name only;
/// it does not check connection health. No setter is provided.
pub struct CppVariable {
  priv device : CppDevice?
  priv name : String
}

///|
/// A read-only C++ Command handle with name and description access only.
/// No command execution method is provided. Lifetime follows CppVariable.
pub struct CppCommand {
  priv device : CppDevice?
  priv name : String
}

///|
/// Test exact membership in one C++ variable-name LIST, like hasDeviceVariable.
/// The variable name is a local search key; only the UPS name is sent.
///
/// ```mbt nocheck
/// let exists = session.has_var_cpp("primary", "ups.status")
/// ```
pub async fn Session::has_var_cpp(
  self : Session,
  ups : String,
  name : String,
) -> Bool {
  self.get_var_names_cpp(ups).contains(name)
}

///|
/// Test exact membership in one C++ command-name LIST, without executing it.
///
/// ```mbt nocheck
/// let exists = session.has_command_cpp("primary", "test.battery.start")
/// ```
pub async fn Session::has_command_cpp(
  self : Session,
  ups : String,
  name : String,
) -> Bool {
  self.get_command_names_cpp(ups).contains(name)
}

///|
/// Find a variable by one LIST VAR, without fetching its value/description.
/// Missing names return an empty unbound handle; errors still propagate.
///
/// ```mbt nocheck
/// let variable = device.get_variable("ups.status")
///
/// let values = variable.get_value()
/// ```
pub async fn CppDevice::get_variable(
  self : CppDevice,
  name : String,
) -> CppVariable {
  if self.require_session().has_var_cpp(self.name, name) {
    { device: Some(self), name, }
  } else {
    { device: None, name: "", }
  }
}

///|
/// Discover sorted unique C++ variables with one LIST VAR, no per-name lookup.
/// Empty names remain bound but is_ok is false, as in the reference.
///
/// ```mbt nocheck
/// let variables = device.get_variables()
/// ```
pub async fn CppDevice::get_variables(self : CppDevice) -> Array[CppVariable] {
  self.get_var_names().map(name => { device: Some(self), name, })
}

///|
/// Discover writable variable objects with one LIST RW, without writing values
/// or checking SET permission. Ordering/empty-name rules follow get_variables.
///
/// ```mbt nocheck
/// let variables = device.get_rw_variables()
/// ```
pub async fn CppDevice::get_rw_variables(
  self : CppDevice,
) -> Array[CppVariable] {
  self.get_rw_var_names().map(name => { device: Some(self), name, })
}

///|
/// Find a command by one LIST CMD, without reading its description or executing.
/// Missing names return an empty unbound handle; errors still propagate.
///
/// ```mbt nocheck
/// let command = device.get_command("test.battery.start")
///
/// let description = command.get_description()
/// ```
pub async fn CppDevice::get_command(
  self : CppDevice,
  name : String,
) -> CppCommand {
  if self.require_session().has_command_cpp(self.name, name) {
    { device: Some(self), name, }
  } else {
    { device: None, name: "", }
  }
}

///|
/// Discover sorted unique C++ commands with one LIST CMD, without executing.
/// Empty names remain bound but is_ok is false.
///
/// ```mbt nocheck
/// let commands = device.get_commands()
/// ```
pub async fn CppDevice::get_commands(self : CppDevice) -> Array[CppCommand] {
  self.get_command_names().map(name => { device: Some(self), name, })
}

///|
/// Return the original name, or empty for a missing variable.
pub fn CppVariable::get_name(self : CppVariable) -> String {
  self.name
}

///|
/// Return the exact parent handle; a missing variable has None. An empty name
/// from a LIST may still have Some(parent).
pub fn CppVariable::get_device(self : CppVariable) -> CppDevice? {
  self.device
}

///|
/// Parent binding and nonempty name only, independent of the Session state.
pub fn CppVariable::is_ok(self : CppVariable) -> Bool {
  self.device is Some(_) && !self.name.is_empty()
}

///|
/// Equality uses this specific parent handle and name, not CppDevice equality.
pub impl Eq for CppVariable with fn equal(self, other) {
  self.name == other.name && cpp_same_parent(self.device, other.device)
}

///|
pub extend CppVariable with Eq::{equal, not_equal}

///|
pub impl Hash for CppVariable with fn hash_combine(self, hasher) {
  hasher.combine(self.device)
  hasher.combine_string(self.name)
}

///|
pub extend CppVariable with Hash::{hash, hash_combine}

///|
fn cpp_same_parent(a : CppDevice?, b : CppDevice?) -> Bool {
  match (a, b) {
    (Some(a), Some(b)) => physical_equal(a.identity, b.identity)
    (None, None) => true
    _ => false
  }
}

///|
fn CppVariable::require_device(self : CppVariable) -> CppDevice raise NutError {
  match self.device {
    Some(device) => device
    None => raise InvalidVariable
  }
}

///|
/// Delegate to the existing C++ value-array getter on the bound Session.
/// An empty but bound name is sent, like the reference; an unbound variable
/// raises InvalidVariable locally instead of dereferencing a null pointer.
///
/// ```mbt nocheck
/// let values = variable.get_value()
/// ```
pub async fn CppVariable::get_value(self : CppVariable) -> Array[String] {
  self.require_device().get_var_values(self.name)
}

///|
/// Read the first C++ variable-description value without refreshing discovery.
/// The unbound guard follows get_value; other errors/cleanup follow the getter.
///
/// ```mbt nocheck
/// let description = variable.get_description()
/// ```
pub async fn CppVariable::get_description(self : CppVariable) -> String {
  let device = self.require_device()
  device.require_session().get_var_description_cpp(device.name, self.name)
}

///|
/// Return the original name, or empty for a missing command.
pub fn CppCommand::get_name(self : CppCommand) -> String {
  self.name
}

///|
/// Return the exact parent handle; a missing command has None.
pub fn CppCommand::get_device(self : CppCommand) -> CppDevice? {
  self.device
}

///|
/// Parent binding and nonempty name only, independent of the Session state.
pub fn CppCommand::is_ok(self : CppCommand) -> Bool {
  self.device is Some(_) && !self.name.is_empty()
}

///|
/// Equality uses the same parent-handle identity rule as CppVariable.
pub impl Eq for CppCommand with fn equal(self, other) {
  self.name == other.name && cpp_same_parent(self.device, other.device)
}

///|
pub extend CppCommand with Eq::{equal, not_equal}

///|
/// Read the first C++ command-description value. No command is executed.
/// A bound empty name is sent; an unbound command raises InvalidCommand locally
/// instead of dereferencing the reference's null pointer.
///
/// ```mbt nocheck
/// let description = command.get_description()
/// ```
pub async fn CppCommand::get_description(self : CppCommand) -> String {
  let device = match self.device {
    Some(device) => device
    None => raise InvalidCommand
  }
  device.require_session().get_command_description_cpp(device.name, self.name)
}

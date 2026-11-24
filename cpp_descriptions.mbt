///|
/// Read the first UPS description value like C++ getDeviceDescription.
/// Uses the explicit C++ raw-name, exact-prefix and UTF-8 word rules. An empty
/// description string is valid; additional values are ignored. A missing first
/// value raises Protocol rather than reproducing unchecked C++ vector indexing.
/// Existing transport, limits and incomplete-read cleanup still apply.
///
/// ```mbt nocheck
/// let description = session.get_ups_description_cpp("primary")
/// ```
pub async fn Session::get_ups_description_cpp(
  self : Session,
  ups : String,
) -> String {
  self.cpp_get_value(cpp_get_request("UPSDESC", ups))
}

///|
/// Read the first variable description like C++ getDeviceVariableDescription.
/// Names are concatenated verbatim after control validation. See
/// get_ups_description_cpp for value and missing-value behavior.
///
/// ```mbt nocheck
/// let description = session.get_var_description_cpp("primary", "ups.model")
/// ```
pub async fn Session::get_var_description_cpp(
  self : Session,
  ups : String,
  name : String,
) -> String {
  self.cpp_get_value(cpp_get_request("DESC", ups + " " + name))
}

///|
/// Read the first command description like C++ getDeviceCommandDescription.
/// This only describes the command; it never submits INSTCMD.
///
/// ```mbt nocheck
/// let description = session.get_command_description_cpp(
///   "primary", "test.battery.start",
/// )
/// ```
pub async fn Session::get_command_description_cpp(
  self : Session,
  ups : String,
  command : String,
) -> String {
  self.cpp_get_value(cpp_get_request("CMDDESC", ups + " " + command))
}

///|
async fn Session::cpp_get_value(self : Session, request : String) -> String {
  let values = self.cpp_get(request)
  guard !values.is_empty() else { raise Protocol("missing C++ GET value") }
  values[0]
}

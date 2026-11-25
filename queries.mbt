///|
#derive(Eq, @debug.Debug)
pub(all) struct Ups {
  name : String
  description : String
}

///|
/// Values remain strings as provided by the server.
#derive(Eq, @debug.Debug)
pub(all) struct Variable {
  name : String
  value : String
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum PowerReading {
  Watts(Double)
  VoltAmperes(Double)
}

///|
pub extend PowerReading with Eq::{equal, not_equal}

///|
pub extend PowerReading with @debug.Debug::{to_repr}

///|
fn Variable::finite_number(self : Variable) -> Double? {
  let number = @string.parse_double(self.value.trim()) catch {
    _ => return None
  }
  if number.is_finite() {
    Some(number)
  } else {
    None
  }
}

///|
/// Read reported load as a percent of capacity for the UPS or an ePDU input.
/// A phase-qualified row describes only that phase. Values may exceed 100.
pub fn Variable::load_percent(self : Variable) -> Double? {
  guard self.name is ("ups.load" | "input.load" | "input.L1.load" | "input.L2.load" | "input.L3.load") else {
    return None
  }
  guard self.finite_number() is Some(value) && value >= 0.0 else { return None }
  Some(value)
}

///|
/// Measured voltage or frequency for an input line.
#derive(Eq, @debug.Debug)
pub(all) enum InputLineReading {
  Volts(Double)
  Hertz(Double)
}

///|
pub extend InputLineReading with Eq::{equal, not_equal}

///|
pub extend InputLineReading with @debug.Debug::{to_repr}

///|
/// Read mains or bypass measurements, including line-to-line and line-to-neutral voltage.
/// The original row name identifies the source and phase pair.
pub fn Variable::input_line_reading(self : Variable) -> InputLineReading? {
  guard self.name.strip_prefix("input.") is Some(input) else { return None }
  let measurement = match input.split_once(".") {
    Some(("bypass" | "servicebypass", rest)) => rest
    _ => input
  }
  match measurement {
    "frequency" => self.finite_number().map(value => Hertz(value))
    _ if is_line_voltage(measurement) =>
      self.finite_number().map(value => Volts(value))
    _ => None
  }
}

///|
fn is_line_voltage(measurement : StringView) -> Bool {
  measurement
  is ("voltage"
  | "L1-L2.voltage"
  | "L2-L3.voltage"
  | "L3-L1.voltage"
  | "L1-N.voltage"
  | "L2-N.voltage"
  | "L3-N.voltage")
}

///|
fn Variable::output_line_measurement(self : Variable) -> StringView? {
  guard self.name.strip_prefix("output.") is Some(output) else { return None }
  match output.split_once(".") {
    Some(("inverter" | "bypass" | "servicebypass", rest)) => Some(rest)
    _ => Some(output)
  }
}

///|
/// Read the measured frequency in Hz for the output or a named output feed.
pub fn Variable::output_frequency_hz(self : Variable) -> Double? {
  guard self.output_line_measurement() is Some("frequency") else { return None }
  self.finite_number()
}

///|
/// Read the measured output voltage in volts. The original variable name
/// identifies the output feed and any line-to-line or line-to-neutral pair.
pub fn Variable::output_voltage_volts(self : Variable) -> Double? {
  guard self.output_line_measurement() is Some(measurement) &&
    is_line_voltage(measurement) else {
    return None
  }
  self.finite_number()
}

///|
/// A battery pack voltage in volts, reported as a measurement or a rating.
#derive(Eq, @debug.Debug)
pub(all) enum BatteryVoltageReading {
  MeasuredVolts(Double)
  NominalVolts(Double)
}

///|
pub extend BatteryVoltageReading with Eq::{equal, not_equal}

///|
pub extend BatteryVoltageReading with @debug.Debug::{to_repr}

///|
/// Read the measured or nominal pack voltage, independently of any cell
/// extrema and configured thresholds.
pub fn Variable::battery_voltage_reading(
  self : Variable,
) -> BatteryVoltageReading? {
  match self.name {
    "battery.voltage" => self.finite_number().map(value => MeasuredVolts(value))
    "battery.voltage.nominal" =>
      self.finite_number().map(value => NominalVolts(value))
    _ => None
  }
}

///|
/// Battery charge as reported by a NUT variable. Threshold variants are
/// configuration percentages; Approximation keeps the device's opaque text.
#derive(Eq, @debug.Debug)
pub(all) enum BatteryChargeReading {
  ReportedPercent(Double)
  Approximation(String)
  LowThreshold(Double)
  WarningThreshold(Double)
  RestartThreshold(Double)
}

///|
pub extend BatteryChargeReading with Eq::{equal, not_equal}

///|
pub extend BatteryChargeReading with @debug.Debug::{to_repr}

///|
/// Classify a battery charge row without using thresholds to infer UPS status.
pub fn Variable::battery_charge_reading(self : Variable) -> BatteryChargeReading? {
  match self.name {
    "battery.charge" => self.finite_number().map(n => ReportedPercent(n))
    "battery.charge.approx" =>
      if self.value.trim().is_empty() { None } else { Some(Approximation(self.value)) }
    "battery.charge.low" => self.finite_number().map(n => LowThreshold(n))
    "battery.charge.warning" => self.finite_number().map(n => WarningThreshold(n))
    "battery.charge.restart" => self.finite_number().map(n => RestartThreshold(n))
    _ => None
  }
}

///|
fn is_outlet_source(source : StringView) -> Bool {
  if source == "outlet" {
    return true
  }
  guard source.strip_prefix("outlet.") is Some(index) else { return false }
  !index.is_empty() && index.iter().all(ch => ch.is_ascii_digit())
}

///|
/// Read the present current in amperes from an individual or aggregate outlet meter.
pub fn Variable::outlet_current_amperes(self : Variable) -> Double? {
  guard self.name.strip_suffix(".current") is Some(source) &&
    is_outlet_source(source) else { return None }
  self.finite_number()
}

///|
fn is_power_source(source : StringView) -> Bool {
  if source == "ups" || is_outlet_source(source) {
    return true
  }
  let domain = match source.rev_find(".") {
    Some(i) if source[i + 1:] is ("L1" | "L2" | "L3") => source[:i]
    _ => source
  }
  match domain {
    "input"
    | "input.bypass"
    | "input.servicebypass"
    | "output"
    | "output.bypass"
    | "output.inverter"
    | "output.servicebypass" => true
    _ => false
  }
}

///|
/// Read measured real or apparent power for this UPS, input, output or outlet.
/// Aggregate and individual phase readings keep their own variable names.
pub fn Variable::power_reading(self : Variable) -> PowerReading? {
  guard self.name.rev_find(".") is Some(i) && is_power_source(self.name[:i]) else {
    return None
  }
  match self.name[i + 1:] {
    "realpower" => self.finite_number().map(value => Watts(value))
    "power" => self.finite_number().map(value => VoltAmperes(value))
    _ => None
  }
}

///|
/// Match a NUT ambient field with or without a numeric probe index.
pub fn Variable::is_ambient_field(self : Variable, field : StringView) -> Bool {
  guard !field.is_empty() && self.name.strip_prefix("ambient.") is Some(tail) else {
    return false
  }
  match tail.split_once(".") {
    Some((index, name)) if !index.is_empty() && index.iter().all(ch => ch.is_ascii_digit()) =>
      name == field
    _ => tail == field
  }
}

///|
/// Read the relative humidity reported by a default or indexed ambient probe, in percent.
pub fn Variable::relative_humidity_percent(self : Variable) -> Double? {
  guard self.is_ambient_field("humidity") else { return None }
  self.finite_number()
}

///|
/// Read a reported UPS, battery or ambient temperature in degrees Celsius.
/// Indexed ambient probes use the NUT name ambient.N.temperature.
pub fn Variable::temperature_celsius(self : Variable) -> Double? {
  guard self.name is ("ups.temperature" | "battery.temperature") ||
    self.is_ambient_field("temperature") else { return None }
  self.finite_number()
}

///|
/// Display the UPS-reported battery.runtime in hours, minutes and whole seconds.
/// Fractional seconds are truncated. Unknown or invalid readings return None.
pub fn format_battery_runtime(value : String) -> String? {
  let raw = value.trim()
  let unsigned = raw.strip_prefix("+").unwrap_or(raw)
  let whole = match unsigned.split_once(".") {
    Some((head, fraction)) => {
      guard !fraction.is_empty() &&
        fraction.iter().all(ch => ch.is_ascii_digit()) else {
        return None
      }
      head
    }
    None => unsigned
  }
  guard !whole.is_empty() && whole.iter().all(ch => ch.is_ascii_digit()) else {
    return None
  }
  let total = @string.parse_int64(whole, base=10) catch { _ => return None }
  let hours = (total / 3600L).to_string().pad_start(2, '0')
  let minutes = (total / 60L % 60L).to_string().pad_start(2, '0')
  let seconds = (total % 60L).to_string().pad_start(2, '0')
  Some(hours + ":" + minutes + ":" + seconds)
}

///|
/// Discover devices without registering a consumer or issuing control requests.
pub async fn Session::list_ups(self : Session) -> Array[Ups] {
  self.read_ups(Session::line)
}

///|
/// Read names and UTF-8 descriptions from one complete LIST UPS response.
/// Rows stay in discovery order, including entries with an empty description.
pub async fn Session::list_ups_utf8(self : Session) -> Array[Ups] {
  self.read_ups(Session::utf8_fields)
}

///|
/// Return the distinct UPS names in the order advertised by LIST UPS.
pub async fn Session::get_ups_names(self : Session) -> Array[String] {
  let seen : Map[String, Unit] = Map([])
  let names = []
  for device in self.list_ups_utf8() {
    if !seen.contains(device.name) {
      seen[device.name] = ()
      names.push(device.name)
    }
  }
  names
}

///|
async fn Session::utf8_fields(self : Session) -> Array[String] {
  let fields = parse_line(self.raw_line())
  check_server(fields)
  fields
}

///|
async fn Session::read_ups(
  self : Session,
  read_line : async (Session) -> Array[String],
) -> Array[Ups] {
  let rows = self.query("LIST UPS", ["UPS"], true, read_line~)
  rows.map(row => { name: row[1], description: row[2], })
}

///|
pub async fn Session::list_vars(
  self : Session,
  ups : String,
) -> Array[Variable] {
  self.read_variable_rows("VAR", ups, Session::line)
}

///|
/// Read the ordered UTF-8 names and values of one complete LIST VAR response.
pub async fn Session::list_vars_utf8(
  self : Session,
  ups : String,
) -> Array[Variable] {
  self.read_variable_rows("VAR", ups, Session::utf8_fields)
}

///|
/// Read a PyNUT-style variable map from one complete LIST VAR response.
pub async fn Session::get_ups_vars(
  self : Session,
  ups : String,
) -> Map[String, String] {
  let readings : Map[String, String] = Map([])
  for variable in self.list_vars_utf8(ups) {
    readings[variable.name] = variable.value
  }
  readings
}

///|
async fn Session::read_variable_rows(
  self : Session,
  kind : String,
  ups : String,
  read_line : async (Session) -> Array[String],
) -> Array[Variable] {
  let rows = self.query(
    "LIST " + kind + " " + quote_argument(ups),
    [kind, ups],
    true,
    read_line~,
  )
  rows.map(row => { name: row[2], value: row[3], })
}

///|
/// Read every variable and all its values with one LIST VAR request.
/// Value arrays retain server order, empty strings and duplicates. Duplicate
/// variable names keep the last row, as in NUT's getDeviceVariableValues map.
/// Map iteration order is not part of this API. A name-only row has no values.
/// The full list must complete before the map is returned; no atomic snapshot
/// or cross-device batch is implied. Uses the existing C-profile LIST parser.
///
/// ```mbt nocheck
/// let values = session.get_all_var_values("demo")
/// // values.get("ups.status") can be Some(["OL CHRG", ""]).
/// ```
pub async fn Session::get_all_var_values(
  self : Session,
  ups : String,
) -> Map[String, Array[String]] {
  self.with_list(["VAR", ups], reader => reader.collect_var_values())
}

///|
/// Read a complete LIST VAR map with NUT escaping and UTF-8 text. A repeated
/// variable replaces its previous array; an empty string is a value.
pub async fn Session::get_all_var_values_utf8(
  self : Session,
  ups : String,
) -> Map[String, Array[String]] {
  let query = ["VAR", ups]
  let rows = self.query(
    list_command(query),
    query,
    true,
    read_line=Session::utf8_fields,
    row_values=1,
    allow_extra_values=true,
  )
  let values : Map[String, Array[String]] = Map([])
  for row in rows {
    values[row[2]] = row[3:].to_owned()
  }
  values
}

///|
async fn ListReader::collect_var_values(
  self : ListReader,
) -> Map[String, Array[String]] {
  let values : Map[String, Array[String]] = Map([])
  while self.next() is Some(row) {
    guard row.length() >= 3 else { raise Protocol("missing variable name") }
    values[row[2]] = row[3:].to_owned()
  }
  values
}

///|
/// Generic libupsclient-style GET. Supply the query tokens without GET;
/// return the complete parsed reply, including the server's echoed prefix.
/// The prefix matches ignoring ASCII case. All value tokens, including empty
/// strings and duplicates, are retained. A prefix-only reply is valid here.
/// Use the dedicated tracking APIs for replies without an echoed query.
/// An empty query or a control character is rejected before sending.
///
/// ```mbt nocheck
/// let reply = session.get(["TYPE", "demo", "ups.model"])
/// // Example: ["TYPE", "demo", "ups.model", "RW", "STRING:32"]
/// ```
pub async fn Session::get(
  self : Session,
  query : Array[String],
) -> Array[String] {
  self.read_get(query, Session::line)
}

///|
async fn Session::read_get(
  self : Session,
  query : Array[String],
  read_line : async (Session) -> Array[String],
) -> Array[String] {
  let row = self.query(get_command(query), [], false, read_line~)[0]
  if row.length() < query.length() {
    raise Protocol("short GET response")
  }
  expect_echo(row[:query.length()].to_owned(), query)
  row
}

///|
async fn Session::get_values(
  self : Session,
  query : Array[String],
) -> Array[String] {
  let row = self.get(query)
  row[query.length():].to_owned()
}

///|
/// Scalar readers use the first value, as upsc does. A missing value remains
/// an explicit error rather than emulating C callers' out-of-bounds access.
async fn Session::get_value(
  self : Session,
  query : Array[String],
  read_line~ : async (Session) -> Array[String] = Session::line,
) -> String {
  let row = self.read_get(query, read_line)
  guard row.length() > query.length() else {
    raise Protocol("missing GET value")
  }
  row[query.length()]
}

///|
/// Read the first value after the echoed query; ignore any additional values.
pub async fn Session::get_var(
  self : Session,
  ups : String,
  name : String,
) -> String {
  self.get_value(["VAR", ups, name])
}

///|
/// Read one UTF-8 variable value, decoding NUT quoted-word escapes.
pub async fn Session::get_var_utf8(
  self : Session,
  ups : String,
  name : String,
) -> String {
  self.get_value(["VAR", ups, name], read_line=Session::utf8_fields)
}

///|
/// Read one UTF-8 scalar; None means the UPS does not support this variable.
pub async fn Session::get_optional_var(
  self : Session,
  ups : String,
  name : String,
) -> String? {
  Some(self.get_var_utf8(ups, name)) catch {
    Server("VAR-NOT-SUPPORTED") => None
    error => raise error
  }
}

///|
/// Read every VAR value in server order, without numeric conversion or
/// deduplication. A prefix-only response returns []; get_var still requires
/// a first value. This reads one variable, not a batch of devices/variables.
///
/// ```mbt nocheck
/// let values = session.get_var_values("demo", "ups.status")
/// // ["OL CHRG"] is one value; ["OL", "CHRG"] is two values.
/// ```
pub async fn Session::get_var_values(
  self : Session,
  ups : String,
  name : String,
) -> Array[String] {
  self.get_values(["VAR", ups, name])
}

///|
/// Read the configured UPS description (or the server's "Unavailable" text).
pub async fn Session::get_ups_description(
  self : Session,
  ups : String,
) -> String {
  self.get_value(["UPSDESC", ups])
}

///|
/// Read the UTF-8 description of a named UPS in one GET UPSDESC request.
pub async fn Session::get_ups_description_utf8(
  self : Session,
  ups : String,
) -> String {
  self.get_value(["UPSDESC", ups], read_line=Session::utf8_fields)
}

///|
/// Read the server's variable description, which may be localized or unavailable.
pub async fn Session::get_var_description(
  self : Session,
  ups : String,
  name : String,
) -> String {
  self.get_value(["DESC", ups, name])
}

///|
/// Read the first UTF-8 variable description and decode NUT quoted-word escapes.
pub async fn Session::get_var_description_utf8(
  self : Session,
  ups : String,
  name : String,
) -> String {
  self.get_value(["DESC", ups, name], read_line=Session::utf8_fields)
}

///|
/// Return all GET TYPE tokens in server order, without coercing variable values.
/// Examples: ["RW", "STRING:32"], ["ENUM", "NUMBER"]. Unknown tokens are retained.
/// An empty array is valid: NUT defines an omitted type as numeric.
/// RW describes server metadata; it does not grant permission to modify a value.
pub async fn Session::get_var_type(
  self : Session,
  ups : String,
  name : String,
) -> Array[String] {
  self.get_values(["TYPE", ups, name])
}

///|
pub extend Ups with Eq::{equal, not_equal}

///|
pub extend Ups with @debug.Debug::{to_repr}

///|
pub extend Variable with Eq::{equal, not_equal}

///|
pub extend Variable with @debug.Debug::{to_repr}

///|
/// Discover writable variables and their current values without modifying them.
pub async fn Session::list_rw(self : Session, ups : String) -> Array[Variable] {
  self.read_variable_rows("RW", ups, Session::line)
}

///|
/// Read the ordered UTF-8 names and current values from one LIST RW response.
pub async fn Session::list_rw_utf8(
  self : Session,
  ups : String,
) -> Array[Variable] {
  self.read_variable_rows("RW", ups, Session::utf8_fields)
}

///|
/// Allowed values in server order. Read the current value separately with get_var.
pub async fn Session::list_enum(
  self : Session,
  ups : String,
  name : String,
) -> Array[String] {
  self.read_enum(ups, name, Session::line)
}

///|
/// Read allowed UTF-8 values in server order, including an empty choice.
pub async fn Session::list_enum_utf8(
  self : Session,
  ups : String,
  name : String,
) -> Array[String] {
  self.read_enum(ups, name, Session::utf8_fields)
}

///|
async fn Session::read_enum(
  self : Session,
  ups : String,
  name : String,
  read_line : async (Session) -> Array[String],
) -> Array[String] {
  let rows = self.query(
    "LIST ENUM " + quote_argument(ups) + " " + quote_argument(name),
    ["ENUM", ups, name],
    true,
    row_values=1,
    read_line~,
  )
  rows.map(row => row[3])
}

///|
/// One advertised interval. Endpoints remain server strings without numeric coercion.
#derive(Eq, @debug.Debug)
pub(all) struct VariableRange {
  min : String
  max : String
}

///|
/// Preserve every interval in server order, including gaps between ranges.
pub async fn Session::list_range(
  self : Session,
  ups : String,
  name : String,
) -> Array[VariableRange] {
  let rows = self.query(
    "LIST RANGE " + quote_argument(ups) + " " + quote_argument(name),
    ["RANGE", ups, name],
    true,
  )
  rows.map(row => { min: row[3], max: row[4], })
}

///|
/// One variable's current value, original type flags and advertised constraints.
#derive(Eq, @debug.Debug)
pub(all) struct VariableOptions {
  value : String
  types : Array[String]
  enum_values : Array[String]
  ranges : Array[VariableRange]
}

///|
pub extend VariableOptions with Eq::{equal, not_equal}

///|
pub extend VariableOptions with @debug.Debug::{to_repr}

///|
/// Read TYPE and VAR, then only the option lists advertised for this variable.
/// Values and range endpoints retain their spelling. The server can change
/// between requests. A failed request propagates without a partial result.
pub async fn Session::get_variable_options(
  self : Session,
  ups : String,
  name : String,
) -> VariableOptions {
  with_optional_timeout(self.timeout_ms, () => {
    let types = self.get_var_type(ups, name)
    let value = self.get_var_utf8(ups, name)
    let enum_values = if types
      .iter()
      .any(t => t.equal_ignore_ascii_case("ENUM")) {
      self.list_enum_utf8(ups, name)
    } else {
      []
    }
    let ranges = if types.iter().any(t => t.equal_ignore_ascii_case("RANGE")) {
      self.list_range(ups, name)
    } else {
      []
    }
    { value, types, enum_values, ranges, }
  })
}

///|
/// Visit the variables advertised by LIST RW in server order. Each callback
/// receives a fresh value and its complete options before the next lookup.
/// A failed lookup or callback stops the visit. Completed callbacks stand.
pub async fn Session::for_each_rw_variable(
  self : Session,
  ups : String,
  visit : async (String, VariableOptions) -> Unit,
) -> Unit {
  let variables = self.list_rw_utf8(ups)
  for variable in variables {
    let options = self.get_variable_options(ups, variable.name)
    visit(variable.name, options)
  }
}

///|
/// Discover command names without executing them. See Session::execute_command
/// for a separate, explicit control request.
pub async fn Session::list_commands(
  self : Session,
  ups : String,
) -> Array[String] {
  let rows = self.query(
    "LIST CMD " + quote_argument(ups),
    ["CMD", ups],
    true,
    row_values=1,
  )
  rows.map(row => row[2])
}

///|
/// Read command names and their descriptions on one connection. Each listed
/// name is queried in wire order. An ERR for a description or a reply with
/// no value falls back to that name. An explicit empty description is retained.
/// LIST failures, transport failures and mismatched echoes propagate.
pub async fn Session::list_command_descriptions(
  self : Session,
  ups : String,
) -> Map[String, String] {
  let header = ["CMD", ups]
  let command = list_command(header)
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    let rows = self.query_unlocked(command, header, true, row_values=1)
    let descriptions : Map[String, String] = Map([])
    for row in rows {
      let name = row[2]
      let query = ["CMDDESC", ups, name]
      let reply = self.query_unlocked(get_command(query), [], false) catch {
        Server(_) => {
          descriptions[name] = name
          continue
        }
        error => raise error
      }
      let fields = reply[0]
      expect_prefix(fields, query)
      descriptions[name] = fields.get(query.length()).unwrap_or(name)
    }
    descriptions
  })
}

///|
/// Read an instant command description without invoking the command.
pub async fn Session::get_command_description(
  self : Session,
  ups : String,
  command : String,
) -> String {
  self.get_value(["CMDDESC", ups, command])
}

///|
pub extend VariableRange with Eq::{equal, not_equal}

///|
pub extend VariableRange with @debug.Debug::{to_repr}

///|
/// Count clients which have issued LOGIN for this UPS, not all TCP connections.
pub async fn Session::get_num_logins(self : Session, ups : String) -> Int32 {
  let value = self.get_value(["NUMLOGINS", ups])
  if value.is_empty() || !value.iter().all(ch => ch.is_ascii_digit()) {
    raise Protocol("invalid login count")
  }
  @string.parse_int(value) catch {
    _ => raise Protocol("invalid login count")
  }
}

///|
/// Preserve the server's LOGIN client addresses, including repeated addresses.
pub async fn Session::list_clients(
  self : Session,
  ups : String,
) -> Array[String] {
  let rows = self.query(
    "LIST CLIENT " + quote_argument(ups),
    ["CLIENT", ups],
    true,
    row_values=1,
  )
  rows.map(row => row[2])
}

///|
/// Group registered client addresses by UPS, preserving their order and repeats
/// as in PyNUT ListClients(). Omit devices without registered clients.
pub async fn Session::list_all_clients(
  self : Session,
) -> Map[String, Array[String]] {
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    let devices = self.query_unlocked("LIST UPS", ["UPS"], true)
    let groups : Map[String, Array[String]] = Map([])
    for device in devices {
      let name = device[1]
      if groups.contains(name) {
        continue
      }
      let query = ["CLIENT", name]
      let rows = self.query_unlocked(
        list_command(query),
        query,
        true,
        row_values=1,
      )
      groups[name] = rows.map(row => row[2])
    }
    groups.filter((_name, addresses) => !addresses.is_empty())
  })
}

///|
/// The server's unmodified VER banner, excluding the line delimiter.
pub async fn Session::get_server_version(self : Session) -> String {
  self.query("VER", [], false, raw=true)[0][0]
}

///|
pub async fn Session::get_net_version(self : Session) -> String {
  self.query("NETVER", [], false, raw=true)[0][0]
}

///|
/// Request PROTVER explicitly; NUT 2.8.4 treats it as a NETVER alias.
pub async fn Session::get_protocol_version(self : Session) -> String {
  self.query("PROTVER", [], false, raw=true)[0][0]
}

///|
/// HELP is informational: NUT omits some supported commands from this response.
pub async fn Session::get_help(self : Session) -> String {
  self.query("HELP", [], false, raw=true)[0][0]
}

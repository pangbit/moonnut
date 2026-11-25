///|
priv enum Operation {
  Ups
  UpsUtf8
  NumLogins(String)
  Clients(String)
  AllClients
  ServerVersion
  NetVersion
  ProtocolVersion
  ServerHelp
  Vars(String)
  VarsUtf8(String)
  Inventory(String, Array[String])
  AllVarValues(String, Bool)
  CppAllVarValues(String)
  DeviceSnapshots(Array[String])
  MultiUpsValues(Array[String])
  CppMultiUpsValues(Array[String])
  Var(String, String)
  VarUtf8(String, String)
  VarValues(String, String)
  CppVarValues(String, String)
  CppUpsDescription(String)
  CppVarDescription(String, String)
  CppCommandDescription(String, String)
  UpsNames
  CppUpsNames
  CppVarNames(String)
  CppRwVarNames(String)
  CppCommandNames(String)
  GetReply(Array[String])
  UpsDescription(String)
  VarDescription(String, String)
  VarType(String, String)
  Options(String, String)
  WritableOptions(String)
  Writable(String)
  WritableUtf8(String)
  EnumValues(String, String, Bool)
  Ranges(String, String)
  Commands(String)
  CommandDescription(String, String)
}

///|
fn usage() -> Unit {
  println("Usage: query --snapshot FILE|- [VARIABLE] [--json]")
  println(
    "Usage: query HOST PORT [--plaintext | --tls | --tls-unverified | --ca FILE] [--ups-names | --ups-utf8 | --vars UPS | --vars-utf8 UPS | --get UPS VARIABLE | --get-utf8 UPS VARIABLE | --ups-desc UPS | --desc UPS VARIABLE | --type UPS VARIABLE | --options UPS VARIABLE | --rw-options-jsonl UPS | --rw UPS | --rw-utf8 UPS | --enum UPS VARIABLE | --enum-utf8 UPS VARIABLE | --range UPS VARIABLE | --commands UPS | --cmd-desc UPS COMMAND | --num-logins UPS | --clients UPS | --all-clients | --server-version | --net-version | --protocol-version | --server-help] [--json]",
  )
  println(
    "Default: try unverified TLS, then plaintext if STARTTLS is refused (NUT CLI policy). Use --tls or --ca FILE to require verified TLS.",
  )
  println(
    "--all-values UPS or --all-values-utf8 UPS reads a variable-to-values map; --get-values UPS VARIABLE reads one variable; --get-reply TYPE ARG... reads the full token reply and must be the final option. Put --json before --get-reply.",
  )
  println(
    "--multi-values [UPS...] reads a pipelined device map. --device-snapshots [UPS...] reads ordered per-device outcomes. Both consume all remaining arguments.",
  )
  println(
    "--get-values-cpp UPS VARIABLE uses the explicit C++ value parser and raw name construction.",
  )
  println(
    "--ups-desc-cpp UPS | --desc-cpp UPS VARIABLE | --cmd-desc-cpp UPS COMMAND reads a C++ first-value description.",
  )
  println(
    "--ups-names-cpp | --var-names-cpp UPS | --rw-names-cpp UPS | --cmd-names-cpp UPS reads a sorted C++ name set.",
  )
  println(
    "--all-values-cpp UPS reads a variable-to-values map using the explicit C++ LIST path.",
  )
  println(
    "--inventory UPS [VARIABLE...] prints values, descriptions and type flags for the selected variables. Omit names for the complete JSON inventory.",
  )
  println(
    "--multi-values-cpp [UPS...] reads an explicit C++ pipeline and consumes all remaining arguments.",
  )
}

///|
fn variable_json(variable : @moonnut.Variable) -> Json {
  @json.Json::object({
    "name": @json.to_json(variable.name),
    "value": @json.to_json(variable.value),
  })
}

///|
fn variables_json(variables : Array[@moonnut.Variable]) -> Json {
  @json.Json::array(variables.map(variable_json))
}

///|
fn print_variables(
  variables : Array[@moonnut.Variable],
  json_output~ : Bool,
) -> Unit {
  if json_output {
    println(variables_json(variables).stringify())
  } else {
    for variable in variables {
      println(variable.name + "\t" + variable.value)
    }
  }
}

///|
fn device_snapshot_json(row : @moonnut.DeviceSnapshot) -> Json {
  let fields : Map[String, Json] = { "ups": @json.to_json(row.ups) }
  let status = match row.reading {
    Variables(values) => {
      fields["variables"] = variables_json(values)
      "ok"
    }
    ServerError(code) => {
      fields["code"] = @json.to_json(code)
      "server_error"
    }
    Incomplete => "incomplete"
    ReadTimedOut => "read_timeout"
    NotAttempted => "not_attempted"
  }
  fields["status"] = @json.to_json(status)
  @json.Json::object(fields)
}

///|
fn ranges_json(ranges : Array[@moonnut.VariableRange]) -> Json {
  @json.Json::array(
    ranges.map(range => {
      @json.Json::object({
        "min": @json.to_json(range.min),
        "max": @json.to_json(range.max),
      })
    }),
  )
}

///|
fn options_json(
  ups : String,
  name : String,
  options : @moonnut.VariableOptions,
) -> Json {
  @json.Json::object({
    "ups": @json.to_json(ups),
    "name": @json.to_json(name),
    "value": @json.to_json(options.value),
    "types": @json.to_json(options.types),
    "enum_values": @json.to_json(options.enum_values),
    "ranges": ranges_json(options.ranges),
  })
}

///|
priv suberror InventoryReadError {
  InventoryReadError(String, String, Error)
  InventorySelectionError(String, String, String)
}

///|
fn resolve_inventory_selection(
  ups : String,
  values : Map[String, Array[String]],
  selected : Array[String],
) -> Array[String] raise InventoryReadError {
  let ascii_key = (name : String) => {
    String::from_iter(name.iter().map(Char::to_ascii_lowercase))
  }
  let listed : Map[String, String?] = Map([])
  for name in values.keys() {
    let key = ascii_key(name)
    // None marks a spelling shared by two distinct listed names.
    listed[key] = if listed.contains(key) { None } else { Some(name) }
  }
  let resolved : Map[String, Unit] = Map([])
  selected.sort_by(String::lexical_compare)
  for name in selected {
    let actual = if values.contains(name) {
      name
    } else {
      match listed.get(ascii_key(name)) {
        Some(Some(found)) => found
        Some(None) => raise InventorySelectionError(ups, name, "is ambiguous")
        None => raise InventorySelectionError(ups, name, "was not listed")
      }
    }
    resolved[actual] = ()
  }
  resolved.keys().collect()
}

///|
async fn variable_inventory(
  session : @moonnut.Session,
  ups : String,
  selected : Array[String],
) -> @json.Json {
  let values = session.get_all_var_values_utf8(ups) catch {
    error => raise InventoryReadError("LIST VAR", ups, error)
  }
  let names = if selected.is_empty() {
    values.keys().collect()
  } else {
    resolve_inventory_selection(ups, values, selected)
  }
  names.sort_by(String::lexical_compare)
  let rows : Map[String, @json.Json] = Map([])
  for name in names {
    let description = session.get_var_description_utf8(ups, name) catch {
      error => raise InventoryReadError("GET DESC", name, error)
    }
    let types = session.get_var_type(ups, name) catch {
      error => raise InventoryReadError("GET TYPE", name, error)
    }
    rows[name] = @json.Json::object({
      "values": @json.to_json(values[name]),
      "description": @json.Json::string(description),
      "types": @json.to_json(types),
    })
  }
  @json.Json::object(rows)
}

///|
/// Connect only to an explicitly supplied server. No default device is polled.
async fn main {
  let args = @env.args()
  if args.length() > 1 && args[1] == "--snapshot" {
    let json_output = args.length() > 3 && args[args.length() - 1] == "--json"
    let end = if json_output { args.length() - 1 } else { args.length() }
    let selected = match args[2:end] {
      [_] => None
      [_, name] if !name.is_empty() && !name.has_prefix("-") => Some(name)
      _ => {
        @stdio.stderr.write(
          "Usage: query --snapshot FILE|- [VARIABLE] [--json]\n",
        )
        @env.exit(2)
      }
    }
    let text = try {
      let data = if args[2] == "-" {
        @stdio.stdin.read_all()
      } else {
        @fs.read_file(args[2])
      }
      @moonnut.decode_upsc_snapshot(data.binary())
    } catch {
      _ => {
        @stdio.stderr.write("Could not read the upsc snapshot.\n")
        @env.exit(1)
      }
    }
    let variables = @moonnut.parse_upsc_snapshot(text) catch {
      _ => {
        @stdio.stderr.write("Expected a complete upsc variable listing.\n")
        @env.exit(1)
      }
    }
    if selected is Some(name) {
      match variables.filter(row => row.name.equal_ignore_ascii_case(name)) {
        [row] =>
          println(
            if json_output {
              variable_json(row).stringify()
            } else {
              row.value
            },
          )
        [] => {
          @stdio.stderr.write(
            "Variable " + name + " was not found in the snapshot.\n",
          )
          @env.exit(1)
        }
        _ => {
          @stdio.stderr.write(
            "Variable " + name + " occurs more than once in the snapshot.\n",
          )
          @env.exit(1)
        }
      }
    } else {
      print_variables(variables, json_output~)
    }
    return
  }
  if args.length() < 3 {
    usage()
    return
  }
  try {
    let mut security = @moonnut.TryTls
    let mut security_set = false
    let mut operation = Ups
    let mut operation_set = false
    let mut json_output = false
    let mut index = 3
    while index < args.length() {
      match args[index] {
        "--json" if !json_output => {
          json_output = true
          index += 1
        }
        "--tls" if !security_set => {
          security = @moonnut.Tls
          security_set = true
          index += 1
        }
        "--tls-unverified" if !security_set => {
          security = @moonnut.TlsUnverified
          security_set = true
          index += 1
        }
        "--plaintext" if !security_set => {
          security = @moonnut.Plaintext
          security_set = true
          index += 1
        }
        "--ca" if !security_set && index + 1 < args.length() => {
          security = @moonnut.TlsCaFile(args[index + 1])
          security_set = true
          index += 2
        }
        "--num-logins" if !operation_set && index + 1 < args.length() => {
          operation = NumLogins(args[index + 1])
          operation_set = true
          index += 2
        }
        "--clients" if !operation_set && index + 1 < args.length() => {
          operation = Clients(args[index + 1])
          operation_set = true
          index += 2
        }
        "--all-clients" if !operation_set => {
          operation = AllClients
          operation_set = true
          index += 1
        }
        "--server-version" if !operation_set => {
          operation = ServerVersion
          operation_set = true
          index += 1
        }
        "--net-version" if !operation_set => {
          operation = NetVersion
          operation_set = true
          index += 1
        }
        "--protocol-version" if !operation_set => {
          operation = ProtocolVersion
          operation_set = true
          index += 1
        }
        "--server-help" if !operation_set => {
          operation = ServerHelp
          operation_set = true
          index += 1
        }
        "--vars" | "--vars-utf8" if !operation_set && index + 1 < args.length() => {
          operation = if args[index] == "--vars-utf8" {
            VarsUtf8(args[index + 1])
          } else {
            Vars(args[index + 1])
          }
          operation_set = true
          index += 2
        }
        "--inventory" if !operation_set && index + 1 < args.length() => {
          let ups = args[index + 1]
          index += 2
          let selected = []
          while index < args.length() && !args[index].has_prefix("--") {
            selected.push(args[index])
            index += 1
          }
          operation = Inventory(ups, selected)
          operation_set = true
        }
        "--all-values-cpp" if !operation_set && index + 1 < args.length() => {
          operation = CppAllVarValues(args[index + 1])
          operation_set = true
          index += 2
        }
        "--all-values" | "--all-values-utf8" if !operation_set &&
          index + 1 < args.length() => {
          operation = AllVarValues(
            args[index + 1],
            args[index] == "--all-values-utf8",
          )
          operation_set = true
          index += 2
        }
        "--multi-values-cpp" if !operation_set => {
          operation = CppMultiUpsValues(args[index + 1:].to_owned())
          operation_set = true
          index = args.length()
        }
        "--device-snapshots" if !operation_set => {
          operation = DeviceSnapshots(args[index + 1:].to_owned())
          operation_set = true
          index = args.length()
        }
        "--multi-values" if !operation_set => {
          operation = MultiUpsValues(args[index + 1:].to_owned())
          operation_set = true
          index = args.length()
        }
        "--ups-utf8" if !operation_set => {
          operation = UpsUtf8
          operation_set = true
          index += 1
        }
        "--ups-names" | "--ups-names-cpp" if !operation_set => {
          operation = if args[index] == "--ups-names" {
            UpsNames
          } else {
            CppUpsNames
          }
          operation_set = true
          index += 1
        }
        "--var-names-cpp" if !operation_set && index + 1 < args.length() => {
          operation = CppVarNames(args[index + 1])
          operation_set = true
          index += 2
        }
        "--rw-names-cpp" if !operation_set && index + 1 < args.length() => {
          operation = CppRwVarNames(args[index + 1])
          operation_set = true
          index += 2
        }
        "--cmd-names-cpp" if !operation_set && index + 1 < args.length() => {
          operation = CppCommandNames(args[index + 1])
          operation_set = true
          index += 2
        }
        "--ups-desc-cpp" if !operation_set && index + 1 < args.length() => {
          operation = CppUpsDescription(args[index + 1])
          operation_set = true
          index += 2
        }
        "--desc-cpp" if !operation_set && index + 2 < args.length() => {
          operation = CppVarDescription(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--cmd-desc-cpp" if !operation_set && index + 2 < args.length() => {
          operation = CppCommandDescription(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--get-values-cpp" if !operation_set && index + 2 < args.length() => {
          operation = CppVarValues(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--get" | "--get-utf8" if !operation_set && index + 2 < args.length() => {
          operation = if args[index] == "--get-utf8" {
            VarUtf8(args[index + 1], args[index + 2])
          } else {
            Var(args[index + 1], args[index + 2])
          }
          operation_set = true
          index += 3
        }
        "--get-values" if !operation_set && index + 2 < args.length() => {
          operation = VarValues(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--get-reply" if !operation_set && index + 1 < args.length() => {
          operation = GetReply(args[index + 1:].to_owned())
          operation_set = true
          index = args.length()
        }
        "--ups-desc" if !operation_set && index + 1 < args.length() => {
          operation = UpsDescription(args[index + 1])
          operation_set = true
          index += 2
        }
        "--desc" if !operation_set && index + 2 < args.length() => {
          operation = VarDescription(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--rw-options-jsonl" if !operation_set && index + 1 < args.length() => {
          operation = WritableOptions(args[index + 1])
          operation_set = true
          index += 2
        }
        "--options" if !operation_set && index + 2 < args.length() => {
          operation = Options(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--type" if !operation_set && index + 2 < args.length() => {
          operation = VarType(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--rw" | "--rw-utf8" if !operation_set && index + 1 < args.length() => {
          operation = if args[index] == "--rw-utf8" {
            WritableUtf8(args[index + 1])
          } else {
            Writable(args[index + 1])
          }
          operation_set = true
          index += 2
        }
        "--enum" | "--enum-utf8" if !operation_set && index + 2 < args.length() => {
          operation = EnumValues(
            args[index + 1],
            args[index + 2],
            args[index] == "--enum-utf8",
          )
          operation_set = true
          index += 3
        }
        "--range" if !operation_set && index + 2 < args.length() => {
          operation = Ranges(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        "--commands" if !operation_set && index + 1 < args.length() => {
          operation = Commands(args[index + 1])
          operation_set = true
          index += 2
        }
        "--cmd-desc" if !operation_set && index + 2 < args.length() => {
          operation = CommandDescription(args[index + 1], args[index + 2])
          operation_set = true
          index += 3
        }
        _ => {
          usage()
          @env.exit(2)
        }
      }
    }
    let port = @string.parse_int(args[2]) catch { _ => 0 }
    guard port >= 1 && port <= 65535 else {
      @stdio.stderr.write("Port must be an integer from 1 to 65535.\n")
      @env.exit(1)
    }
    let client = @moonnut.Client::new(
      args[1],
      port~,
      security~,
      username?=@env.get_env_var("MOONNUT_USERNAME"),
      password?=@env.get_env_var("MOONNUT_PASSWORD"),
    )
    match operation {
      Inventory(ups, selected) => {
        let result = client.with_session(session => {
          variable_inventory(session, ups, selected)
        })
        println(result.stringify())
      }
      CppAllVarValues(ups) =>
        println(@json.to_json(client.get_all_var_values_cpp(ups)).stringify())
      UpsNames => println(@json.to_json(client.get_ups_names()).stringify())
      CppUpsNames =>
        println(@json.to_json(client.get_ups_names_cpp()).stringify())
      CppVarNames(ups) =>
        println(@json.to_json(client.get_var_names_cpp(ups)).stringify())
      CppRwVarNames(ups) =>
        println(@json.to_json(client.get_rw_var_names_cpp(ups)).stringify())
      CppCommandNames(ups) =>
        println(@json.to_json(client.get_command_names_cpp(ups)).stringify())
      CppUpsDescription(ups) =>
        println(@json.to_json(client.get_ups_description_cpp(ups)).stringify())
      CppVarDescription(ups, name) =>
        println(
          @json.to_json(client.get_var_description_cpp(ups, name)).stringify(),
        )
      CppCommandDescription(ups, command) =>
        println(
          @json.to_json(client.get_command_description_cpp(ups, command)).stringify(),
        )
      CppVarValues(ups, name) => {
        let values = client.get_var_values_cpp(ups, name)
        // This extra example format exposes every returned C++ value.
        println(@json.to_json(values).stringify())
      }
      CppMultiUpsValues(devices) =>
        println(
          @json.to_json(client.get_multi_ups_var_values_cpp(devices)).stringify(),
        )
      DeviceSnapshots(devices) => {
        let snapshots = client.read_device_snapshots(devices) catch {
          _ => {
            @stdio.stderr.write("Could not read device snapshots.\n")
            @env.exit(1)
          }
        }
        println(
          @json.Json::array(snapshots.map(device_snapshot_json)).stringify(),
        )
      }
      MultiUpsValues(devices) => {
        let values = client.get_multi_ups_var_values(devices)
        // A nested object preserves the complete value arrays in either mode.
        println(@json.to_json(values).stringify())
      }
      AllVarValues(ups, utf8) => {
        let values = if utf8 {
          client.get_all_var_values_utf8(ups) catch {
            error => {
              let reason = match error {
                @moonnut.NutError::Server(code) => " (" + code + ")"
                _ => ""
              }
              @stdio.stderr.write(
                "Could not read variable values" + reason + ".\n",
              )
              @env.exit(1)
            }
          }
        } else {
          client.get_all_var_values(ups)
        }
        if json_output {
          println(@json.to_json(values).stringify())
        } else {
          for name, entries in values {
            println(name + ": " + @json.to_json(entries).stringify())
          }
        }
      }
      GetReply(query) => {
        let reply = client.get(query)
        if json_output {
          println(@json.to_json(reply).stringify())
        } else {
          for token in reply {
            println(token)
          }
        }
      }
      NumLogins(ups) => {
        let count = client.get_num_logins(ups)
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "num_logins": @json.Json::number(count.to_double()),
            }).stringify(),
          )
        } else {
          println(count)
        }
      }
      Clients(ups) => {
        let addresses = client.list_clients(ups)
        if json_output {
          println(
            @json.Json::array(
              addresses.map(address => @json.Json::string(address)),
            ).stringify(),
          )
        } else {
          for address in addresses {
            println(address)
          }
        }
      }
      AllClients =>
        println(@json.to_json(client.list_all_clients()).stringify())
      ServerVersion | NetVersion | ProtocolVersion | ServerHelp => {
        let value = match operation {
          ServerVersion => client.get_server_version()
          NetVersion => client.get_net_version()
          ProtocolVersion => client.get_protocol_version()
          _ => client.get_help()
        }
        if json_output {
          println(@json.Json::string(value).stringify())
        } else {
          println(value)
        }
      }
      Ups | UpsUtf8 => {
        let devices = if operation is UpsUtf8 {
          client.list_ups_utf8()
        } else {
          client.list_ups()
        }
        if json_output {
          let value = @json.Json::array(
            devices.map(ups => {
              @json.Json::object({
                "name": @json.Json::string(ups.name),
                "description": @json.Json::string(ups.description),
              })
            }),
          )
          println(value.stringify())
        } else {
          for ups in devices {
            println(ups.name + "\t" + ups.description)
          }
        }
      }
      Vars(ups) | VarsUtf8(ups) | Writable(ups) | WritableUtf8(ups) => {
        let variables = match operation {
          VarsUtf8(_) => client.list_vars_utf8(ups)
          Writable(_) => client.list_rw(ups)
          WritableUtf8(_) => client.list_rw_utf8(ups)
          _ => client.list_vars(ups)
        }
        print_variables(variables, json_output~)
      }
      UpsDescription(ups) => {
        let description = client.get_ups_description_utf8(ups)
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "description": @json.Json::string(description),
            }).stringify(),
          )
        } else {
          println(description)
        }
      }
      VarDescription(ups, name) => {
        let description = client.get_var_description_utf8(ups, name)
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "name": @json.Json::string(name),
              "description": @json.Json::string(description),
            }).stringify(),
          )
        } else {
          println(description)
        }
      }
      Options(ups, name) => {
        let options = client.get_variable_options(ups, name) catch {
          _ => {
            @stdio.stderr.write("Could not read variable options.\n")
            @env.exit(1)
          }
        }
        println(options_json(ups, name, options).stringify())
      }
      WritableOptions(ups) =>
        client.for_each_rw_variable(ups, (name, options) => {
          @stdio.stdout.write(
            options_json(ups, name, options).stringify() + "\n",
          )
        }) catch {
          _ => {
            @stdio.stderr.write("Could not finish reading variable options.\n")
            @env.exit(1)
          }
        }
      VarType(ups, name) => {
        let types = client.get_var_type(ups, name)
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "name": @json.Json::string(name),
              "types": @json.Json::array(
                types.map(value => @json.Json::string(value)),
              ),
            }).stringify(),
          )
        } else {
          println(types.join(" "))
        }
      }
      EnumValues(ups, name, _) | VarValues(ups, name) => {
        let values = match operation {
          EnumValues(_, _, true) => client.list_enum_utf8(ups, name)
          VarValues(_, _) => client.get_var_values(ups, name)
          _ => client.list_enum(ups, name)
        }
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "name": @json.Json::string(name),
              "values": @json.Json::array(
                values.map(value => @json.Json::string(value)),
              ),
            }).stringify(),
          )
        } else {
          for value in values {
            println(value)
          }
        }
      }
      Ranges(ups, name) => {
        let ranges = client.list_range(ups, name)
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "name": @json.Json::string(name),
              "ranges": ranges_json(ranges),
            }).stringify(),
          )
        } else {
          for range in ranges {
            println(range.min + "\t" + range.max)
          }
        }
      }
      Commands(ups) => {
        let commands = client.list_commands(ups)
        if json_output {
          println(
            @json.Json::array(
              commands.map(command => @json.Json::string(command)),
            ).stringify(),
          )
        } else {
          for command in commands {
            println(command)
          }
        }
      }
      CommandDescription(ups, command) => {
        let description = client.get_command_description(ups, command)
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "command": @json.Json::string(command),
              "description": @json.Json::string(description),
            }).stringify(),
          )
        } else {
          println(description)
        }
      }
      Var(ups, name) | VarUtf8(ups, name) => {
        let value = try {
          match operation {
            VarUtf8(_, _) => client.get_var_utf8(ups, name)
            _ => client.get_var(ups, name)
          }
        } catch {
          @moonnut.NutError::Server(code) if code == "DATA-STALE" ||
            code == "DRIVER-NOT-CONNECTED" ||
            code == "UNKNOWN-UPS" ||
            code == "VAR-NOT-SUPPORTED" => {
            @stdio.stderr.write("Could not read variable (\{code}).\n")
            @env.exit(1)
          }
          error => raise error
        }
        if json_output {
          println(
            @json.Json::object({
              "ups": @json.Json::string(ups),
              "name": @json.Json::string(name),
              "value": @json.Json::string(value),
            }).stringify(),
          )
        } else {
          println(value)
        }
      }
    }
  } catch {
    InventorySelectionError(ups, name, reason) => {
      let device = @json.Json::string(ups).stringify()
      let variable = @json.Json::string(name).stringify()
      @stdio.stderr.write("Variable \{variable} \{reason} for \{device}.\n")
      @env.exit(1)
    }
    InventoryReadError(stage, name, error) => {
      let reason = match error {
        @moonnut.NutError::Server("VAR-NOT-SUPPORTED") =>
          "variable no longer supported (VAR-NOT-SUPPORTED)"
        @moonnut.NutError::Server(code) => "server error (" + code + ")"
        @moonnut.NutError::UnexpectedEof
        | @moonnut.NutError::ConnectionClosed => "server disconnected"
        _ if stage == "LIST VAR" => "variable list unavailable"
        _ => "metadata read failed"
      }
      let subject = @json.Json::string(name).stringify()
      @stdio.stderr.write(
        "Inventory failed at \{stage} for \{subject}: \{reason}\n",
      )
      @env.exit(1)
    }
    @moonnut.NutError::NoDeviceData => {
      @stdio.stderr.write("Error: Invalid device\n")
      @env.exit(1)
    }
    // Do not echo credentials, arguments or untrusted responses in a CLI error.
    _ => {
      @stdio.stderr.write(
        "Query failed. Check TLS trust, access and server availability.\n",
      )
      @env.exit(1)
    }
  }
}

///|
fn error_text(error : Error) -> String {
  match error {
    @moonnut.NutError::InvalidDevice => "Invalid device"
    @moonnut.NutError::Server(code) => code
    @moonnut.NutError::Protocol("invalid C++ LIST response") =>
      "Invalid response"
    _ => error.to_string()
  }
}

///|
fn metadata(device : @moonnut.CppDevice) -> @json.Json {
  {
    "name": @json.to_json(device.get_name()),
    "valid": @json.to_json(device.is_ok()),
    "bound": @json.to_json(device.get_session() is Some(_)),
  }
}

///|
fn variable_metadata(value : @moonnut.CppVariable) -> @json.Json {
  {
    "name": @json.to_json(value.get_name()),
    "valid": @json.to_json(value.is_ok()),
    "bound": @json.to_json(value.get_device() is Some(_)),
  }
}

///|
fn command_metadata(value : @moonnut.CppCommand) -> @json.Json {
  {
    "name": @json.to_json(value.get_name()),
    "valid": @json.to_json(value.is_ok()),
    "bound": @json.to_json(value.get_device() is Some(_)),
  }
}

///|
async fn members(
  session : @moonnut.Session,
  mode : String,
  key : String,
) -> @json.Json {
  if mode == "has-members" {
    let variable = session.has_var_cpp("demo", key)
    let command = session.has_command_cpp("demo", key)
    return {
      "variable": @json.to_json(variable),
      "command": @json.to_json(command),
    }
  }
  let device = session.get_device_cpp("demo")
  if mode == "members-var" {
    return @json.to_json(device.get_variables().map(variable_metadata))
  }
  if mode == "members-rw" {
    return @json.to_json(device.get_rw_variables().map(variable_metadata))
  }
  if mode == "members-cmd" {
    return @json.to_json(device.get_commands().map(command_metadata))
  }
  if mode == "members-empty" {
    let variables = device.get_variables().map(variable_metadata)
    let writable = device.get_rw_variables().map(variable_metadata)
    let commands = device.get_commands().map(command_metadata)
    return {
      "variables": @json.to_json(variables),
      "writable": @json.to_json(writable),
      "commands": @json.to_json(commands),
    }
  }
  if mode == "members-missing" {
    let variable = device.get_variable("missing")
    let other_var = device.get_variable("other")
    let command = device.get_command("missing")
    let other_cmd = device.get_command("other")
    return {
      "variable": variable_metadata(variable),
      "command": command_metadata(command),
      "missing_vars_equal": @json.to_json(variable == other_var),
      "missing_cmds_equal": @json.to_json(command == other_cmd),
    }
  }
  if mode == "members-identity" {
    let other = session.get_device_cpp("demo")
    let same_device = device
    let variable = device.get_variable("x")
    let same_var = same_device.get_variable("x")
    let other_var = other.get_variable("x")
    let command = device.get_command("x")
    let same_cmd = same_device.get_command("x")
    let other_cmd = other.get_command("x")
    return {
      "devices_equal": @json.to_json(device == other),
      "same_var": @json.to_json(variable == same_var),
      "different_var": @json.to_json(variable == other_var),
      "same_cmd": @json.to_json(command == same_cmd),
      "different_cmd": @json.to_json(command == other_cmd),
      "parent_equal": @json.to_json(variable.get_device().unwrap() == device),
    }
  }
  let output : Map[String, @json.Json] = Map([])
  if mode == "members-error" {
    try device.get_variable("x") catch {
      error => output["variable_error"] = @json.to_json(error_text(error))
    } noraise {
      _ => fail("expected discovery error")
    }
    output["connected_after_var_error"] = @json.to_json(!session.is_closed())
    let variable = device.get_variable("x")
    output["value"] = @json.to_json(variable.get_value())
    try device.get_command("x") catch {
      error => output["command_error"] = @json.to_json(error_text(error))
    } noraise {
      _ => fail("expected discovery error")
    }
    output["connected_after_cmd_error"] = @json.to_json(!session.is_closed())
    let command = device.get_command("x")
    output["description"] = @json.to_json(command.get_description())
    return @json.Json::object(output)
  }
  let empty = mode == "members-bound-empty"
  let variable = device.get_variable(if empty { "" } else { "ups.标签" })
  let command = device.get_command(if empty { "" } else { "test.标签" })
  output["variable"] = variable_metadata(variable)
  output["command"] = command_metadata(command)
  output["value"] = @json.to_json(variable.get_value())
  output["variable_description"] = @json.to_json(variable.get_description())
  output["command_description"] = @json.to_json(command.get_description())
  session.close()
  output["var_valid_after_close"] = @json.to_json(variable.is_ok())
  output["cmd_valid_after_close"] = @json.to_json(command.is_ok())
  output["parent_closed"] = @json.to_json(
    variable.get_device().unwrap().get_session().unwrap().is_closed(),
  )
  @json.Json::object(output)
}

///|
async fn main {
  let args = @env.args()
  guard args.length() == 4 else { fail("expected PORT MODE NAME") }
  let session = @moonnut.Client::new(
    "127.0.0.1",
    port=@string.parse_int(args[1]),
    security=@moonnut.Plaintext,
  ).connect()
  defer session.close()
  let result : @json.Json = try {
    if args[2] == "has-members" || args[2].has_prefix("members-") {
      members(session, args[2], args[3])
    } else if args[2] == "devices" {
      @json.to_json(session.get_devices_cpp().map(metadata))
    } else if args[2] == "has" {
      @json.to_json(session.has_device_cpp(args[3]))
    } else {
      let device = session.get_device_cpp(args[3])
      let output : Map[String, @json.Json] = {
        "device": metadata(device),
        "copy_equal": @json.to_json(device == device),
        "same_parent": @json.to_json(
          match device.get_session() {
            Some(parent) => physical_equal(parent, session)
            None => false
          },
        ),
      }
      if args[2] == "read" {
        output["description"] = @json.to_json(device.get_description())
        output["values"] = @json.to_json(device.get_var_values("ups.status"))
        output["all"] = @json.to_json(device.get_all_var_values())
        output["variables"] = @json.to_json(device.get_var_names())
        output["writable"] = @json.to_json(device.get_rw_var_names())
        output["commands"] = @json.to_json(device.get_command_names())
      } else if args[2] == "error" {
        try device.get_command_names() catch {
          error => output["error"] = @json.to_json(error_text(error))
        } noraise {
          values => output["unexpected_names"] = @json.to_json(values)
        }
        output["connected_after_error"] = @json.to_json(!session.is_closed())
        output["follow"] = @json.to_json(device.get_var_values("ups.status"))
      } else if !device.is_ok() {
        let errors : Array[String] = []
        for index in 0..<6 {
          try {
            match index {
              0 => ignore(device.get_description())
              1 => ignore(device.get_var_values("ups.status"))
              2 => ignore(device.get_all_var_values())
              3 => ignore(device.get_var_names())
              4 => ignore(device.get_rw_var_names())
              _ => ignore(device.get_command_names())
            }
          } catch {
            error => errors.push(error_text(error))
          } noraise {
            _ => errors.push("unexpected success")
          }
        }
        output["invalid_reads"] = @json.to_json(errors)
      }
      session.close()
      output["valid_after_close"] = @json.to_json(device.is_ok())
      output["connected_after_close"] = @json.to_json(!session.is_closed())
      @json.Json::object(output)
    }
  } catch {
    error => { "error": @json.to_json(error_text(error)) }
  }
  println(result.stringify())
}

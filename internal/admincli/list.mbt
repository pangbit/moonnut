///|
async fn list_commands(session : @moonnut.Session, ups : String) -> Unit {
  let names = session.list_commands(ups)
  println("Instant commands supported on UPS [" + ups + "]:\n")
  for name in names {
    let desc = Some(session.get_command_description(ups, name)) catch {
      _ => None
    }
    println(
      name +
      (match desc {
        Some(text) => " - " + text
        None => ""
      }),
    )
  }
}

///|
async fn writable_value(
  session : @moonnut.Session,
  ups : String,
  name : String,
  operation : String,
) -> String {
  session.get_var(ups, name) catch {
    @moonnut.NutError::Server(_) | @moonnut.NutError::UnexpectedEof =>
      raise CliFailure(operation + ": can't get current value of " + name)
    error => raise error
  }
}

///|
async fn print_options(
  session : @moonnut.Session,
  query : Array[String],
  heading : String,
  value_fields : Int32,
  render : (Array[String]) -> (String, Bool),
) -> Unit {
  let mut started = false
  session.with_list(query, reader => {
    started = true
    // upsrw prints the type after its first list read, including an empty list.
    let mut next = reader.next()
    println(heading)
    while next is Some(row) {
      if row.length() != query.length() + value_fields {
        raise CliFailure("Error: connection or protocol failure")
      }
      let (label, selected) = render(row)
      println(
        "Option: \"" + label + "\"" + (if selected { " SELECTED" } else { "" }),
      )
      next = reader.next()
    }
  }) catch {
    @moonnut.NutError::UnexpectedEof if !started =>
      raise CliFailure("Error: Server disconnected")
    error => raise error
  }
}

///|
async fn enumeration(
  session : @moonnut.Session,
  ups : String,
  name : String,
  kind : String,
  length : Int64,
) -> Unit {
  let value = writable_value(session, ups, name, "do_enum")
  let heading = match kind {
    "STRING" => "Type: ENUM STRING\nMaximum length: " + length.to_string()
    "" => "Type: ENUM"
    _ => "Type: ENUM " + kind
  }
  print_options(session, ["ENUM", ups, name], heading, 1, row => {
    (row[3], row[3] == value)
  })
}

///|
async fn variable_type(
  session : @moonnut.Session,
  ups : String,
  name : String,
) -> Unit {
  let types = session.get_var_type(ups, name) catch {
    _ => {
      println("Unknown type")
      return
    }
  }
  let mut is_enum = false
  for kind in types {
    if kind.equal_ignore_ascii_case("ENUM") {
      is_enum = true
      continue
    }
    if kind.equal_ignore_ascii_case("RANGE") {
      let value = integer_prefix(writable_value(session, ups, name, "do_range"))
      print_options(session, ["RANGE", ups, name], "Type: RANGE NUMBER", 2, row => {
        let low = integer_prefix(row[3])
        let high = integer_prefix(row[4])
        (
          low.to_string() + "-" + high.to_string(),
          value >= low && value <= high,
        )
      })
      return
    }
    if kind.length() >= 7 && kind[:7].equal_ignore_ascii_case("STRING:") {
      let length = integer_prefix(kind[7:].to_owned())
      if is_enum {
        enumeration(session, ups, name, "STRING", length)
      } else {
        let value = writable_value(session, ups, name, "do_string")
        println("Type: STRING")
        println("Maximum length: " + length.to_string())
        println("Value: " + value)
      }
      return
    }
    if kind.equal_ignore_ascii_case("NUMBER") {
      if is_enum {
        enumeration(session, ups, name, "NUMBER", 0L)
      } else {
        let value = writable_value(session, ups, name, "do_number")
        println("Type: NUMBER")
        println("Value: " + value)
      }
      return
    }
    if !kind.equal_ignore_ascii_case("RW") {
      println("Type: " + kind + " (unrecognized)")
    }
  }
  if is_enum {
    enumeration(session, ups, name, "", 0L)
  }
}

///|
async fn list_writable(session : @moonnut.Session, ups : String) -> Unit {
  let variables = session.list_rw(ups)
  for variable in variables {
    println("[" + variable.name + "]")
    let description = session.get_var_description(ups, variable.name) catch {
      _ => "Description unavailable"
    }
    println(description)
    variable_type(session, ups, variable.name)
    println("")
  }
}

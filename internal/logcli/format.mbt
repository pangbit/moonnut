///|
#borrow(format)
extern "C" fn format_time(format : Bytes, now : Int64) -> Bytes = "moonnut_upslog_format_time"

///|
extern "C" fn hostname() -> Bytes = "moonnut_upslog_hostname"

///|
extern "C" fn getpid() -> Int32 = "moonnut_upslog_pid"

///|
priv enum Segment {
  Literal(String)
  Variable(String)
  Time(String)
  Elapsed
  Host
  UpsHost
  Pid
  Invalid
}

///|
fn compile_format(format : String) -> Array[Segment] {
  let chars = format.to_array()
  let segments : Array[Segment] = []
  let mut literal = ""
  let flush = () => {
    if !literal.is_empty() {
      segments.push(Literal(literal))
      literal = ""
    }
  }
  let mut index = 0
  while index < chars.length() {
    if chars[index] != '%' {
      literal += chars[index].to_string()
      index += 1
      continue
    }
    if index + 1 < chars.length() && chars[index + 1] == '%' {
      literal += "%"
      index += 2
      continue
    }
    if index + 1 < chars.length() && chars[index + 1] == 't' {
      literal += "\t"
      index += 2
      continue
    }
    flush()
    let mut end = index + 1
    while end < chars.length() && chars[end] != '%' {
      end += 1
    }
    if end == chars.length() {
      segments.push(Invalid)
      index += 1
      continue
    }
    let command = String::from_array(chars[index + 1:end])
    let (name, argument) = match command.split_once(" ") {
      Some((name, argument)) => (name, argument.to_owned())
      None => (command, "")
    }
    if name.equal_ignore_ascii_case("HOST") {
      segments.push(Host)
    } else if name.equal_ignore_ascii_case("UPSHOST") {
      segments.push(UpsHost)
    } else if name.equal_ignore_ascii_case("PID") {
      segments.push(Pid)
    } else if name.equal_ignore_ascii_case("ETIME") {
      segments.push(Elapsed)
    } else if name.equal_ignore_ascii_case("TIME") && !argument.is_empty() {
      segments.push(Time(argument))
    } else if name.equal_ignore_ascii_case("VAR") &&
      !argument.is_empty() &&
      argument.contains(".") {
      segments.push(Variable(argument))
    } else {
      segments.push(Invalid)
    }
    index = end + 1
  }
  flush()
  segments
}

///|
async fn render(
  segments : Array[Segment],
  monhost : String,
  read_var : async (String) -> String,
  clock~ : () -> Int64 = now_seconds,
) -> String {
  let out = StringBuilder()
  for segment in segments {
    match segment {
      Literal(text) => out.write_string(text)
      Variable(name) => out.write_string(read_var(name) catch { _ => "NA" })
      Time(format) =>
        out.write_string(
          @utf8.decode(format_time(@utf8.encode(format), clock())),
        )
      Elapsed => out.write_string(clock().to_string())
      Host => out.write_string(@utf8.decode(hostname()))
      UpsHost => out.write_string(monhost)
      Pid => out.write_string(getpid().to_string())
      Invalid => out.write_string("INVALID")
    }
  }
  out.to_string()
}

///|
/// A caller-owned mapping of the NUT C library's default connect timeout.
pub struct DefaultConnectTimeout {
  priv mut value : (Int64, Int32)
}

///|
/// Start with C's built-in blocking timeout.
pub fn DefaultConnectTimeout::new() -> DefaultConnectTimeout {
  { value: (0L, 0), }
}

///|
/// Return the whole seconds and microsecond remainder, as in a timeval.
pub fn DefaultConnectTimeout::get(
  self : DefaultConnectTimeout,
) -> (Int64, Int32) {
  self.value
}

///|
/// Accept decimal seconds or reset to zero with None. Return 0 on success.
/// Invalid input returns -1 and keeps the previously selected value.
pub fn DefaultConnectTimeout::set(
  self : DefaultConnectTimeout,
  seconds : String?,
) -> Int32 {
  guard seconds is Some(input) else {
    self.value = (0L, 0)
    return 0
  }
  let text = c_prefix(input).trim(chars=" \t\r\n\u000b\u000c")
  guard !text.contains("_") else { return -1 }
  let parsed = @string.parse_double(text) catch { _ => return -1 }
  guard parsed.is_finite() && parsed < 9223372036854775808.0 else { return -1 }
  // strtod reports underflow for a nonzero mantissa rounded to zero/subnormal.
  let magnitude = parsed.abs()
  if magnitude < 2.2250738585072014e-308 {
    let tail = text.trim_start(chars="+-0.")
    guard tail.is_empty() || tail.has_prefix("e") || tail.has_prefix("E") else {
      return -1
    }
  }
  // NUT compares to zero using DBL_EPSILON before checking the sign.
  if magnitude <= 2.220446049250313e-16 {
    self.value = (0L, 0)
    return 0
  }
  guard parsed > 0.0 else { return -1 }
  let sec = parsed.to_int64()
  let scaled = parsed * 1000000.0
  // NUT truncates the scaled double before taking the remainder. For values
  // outside its signed-int cast range, compute a normalized remainder safely.
  let usec = if scaled < 2147483648.0 {
    scaled.to_int() % 1000000
  } else {
    ((parsed - sec.to_double()) * 1000000.0).to_int()
  }
  self.value = (sec, usec)
  0
}

///|
/// Reset to zero, then apply program default, environment, config and CLI.
/// Return -1 only when values were supplied and every one failed.
pub fn DefaultConnectTimeout::init(
  self : DefaultConnectTimeout,
  cli_secs? : String,
  config_secs? : String,
  default_secs? : String,
  env_secs~ : String? = @env.get_env_var("NUT_DEFAULT_CONNECT_TIMEOUT"),
) -> Int32 {
  self.value = (0L, 0)
  let mut supplied = false
  let mut applied = false
  for value in [default_secs, env_secs, config_secs, cli_secs] {
    if value is Some(_) {
      supplied = true
      if self.set(value) == 0 {
        applied = true
      }
    }
  }
  if supplied && !applied {
    -1
  } else {
    0
  }
}

///|
/// Convert explicitly for Client::new(connect_timeout_ms=...). Truncate to
/// milliseconds, with a minimum of 1 for a positive timeval and 0 for blocking.
pub fn DefaultConnectTimeout::to_milliseconds(
  self : DefaultConnectTimeout,
) -> Int32 raise NutError {
  let (sec, usec) = self.value
  let partial_ms = usec / 1000
  if sec > 2147483L || (sec == 2147483L && partial_ms > 647) {
    raise InvalidArgument("connect timeout exceeds Int32 milliseconds")
  }
  let ms = sec * 1000L + partial_ms.to_int64()
  if ms == 0L && usec > 0 {
    1
  } else {
    ms.to_int()
  }
}

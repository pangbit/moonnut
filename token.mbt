///|
#derive(Eq, @debug.Debug)
pub(all) struct TokenAddition {
  value : String
  result : Int32
}

///|
pub extend TokenAddition with Eq::{equal, not_equal}

///|
pub extend TokenAddition with @debug.Debug::{to_repr}

///|
fn c_prefix(value : String) -> String {
  match value.find("\u0000") {
    Some(index) => value[:index].to_owned()
    None => value
  }
}

///|
/// Return whether a case-sensitive token occurs at space or string boundaries.
///
/// ```mbt check
/// test "contains token" {
///   assert_true(@moonnut.str_contains_token("OL OB LB", "OB"))
///   assert_false(@moonnut.str_contains_token("OL XOB", "OB"))
/// }
/// ```
pub fn str_contains_token(value : String, token : String) -> Bool {
  let value = c_prefix(value)
  let token = c_prefix(token)
  if value.is_empty() || token.is_empty() {
    return false
  }
  if token.contains(" ") &&
    (
      value == token ||
      value.has_prefix(token + " ") ||
      value.has_suffix(" " + token) ||
      value.contains(" " + token + " ")
    ) {
    return true
  }
  for part in value.split(" ") {
    if part == token {
      return true
    }
  }
  false
}

///|
fn allow_token(
  callback : ((String, Int32, String) -> Bool)?,
  target : String,
  capacity : Int32,
  token : String,
) -> Bool {
  match callback {
    Some(validate) => validate(target, capacity, token)
    None => true
  }
}

///|
fn add_single_token(
  target : String,
  token : String,
  capacity : Int32,
  callback_always : ((String, Int32, String) -> Bool)?,
  callback_unique : ((String, Int32, String) -> Bool)?,
) -> TokenAddition {
  if !allow_token(callback_always, target, capacity, token) {
    return { value: target, result: -3, }
  }
  if str_contains_token(target, token) {
    return { value: target, result: 0, }
  }
  if !allow_token(callback_unique, target, capacity, token) {
    return { value: target, result: -3, }
  }
  let required = @utf8.encode(target).length() +
    (if target.is_empty() { 0 } else { 1 }) +
    @utf8.encode(token).length() +
    1
  if capacity < required {
    return { value: target, result: -1, }
  }
  let value = target + (if target.is_empty() { "" } else { " " }) + token
  if capacity == required {
    let bytes = @utf8.encode(value)
    return { value: @utf8.decode_lossy(bytes[:capacity - 2]), result: 1, }
  }
  { value, result: 1, }
}

///|
/// Add unique space-separated tokens, returning the resulting string and C status.
/// Statuses: 1 added, 0 already present, -1 capacity, -2 empty, -3 callback rejected.
/// Exact capacity truncates the final byte, matching the reference's snprintfcat.
///
/// ```mbt check
/// test "add unique token" {
///   assert_eq(@moonnut.str_add_unique_token("OL", "OB", capacity=7), {
///     value: "OL OB",
///     result: 1,
///   })
/// }
/// ```
pub fn str_add_unique_token(
  target : String,
  token : String,
  capacity~ : Int32,
  callback_always? : (String, Int32, String) -> Bool,
  callback_unique? : (String, Int32, String) -> Bool,
) -> TokenAddition raise NutError {
  if capacity < 0 {
    raise InvalidArgument("negative token capacity")
  }
  let target = c_prefix(target)
  let token = c_prefix(token)
  if token.is_empty() {
    return { value: target, result: -2, }
  }
  let mut value = target
  let mut result = -2
  for part in token.split(" ").filter(part => !part.is_empty()) {
    let addition = add_single_token(
      value,
      part.to_owned(),
      capacity,
      callback_always,
      callback_unique,
    )
    if result == -2 ||
      addition.result < 0 ||
      (result >= 0 && addition.result >= result) {
      result = addition.result
    }
    value = addition.value
  }
  { value, result, }
}

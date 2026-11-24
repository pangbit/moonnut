///|
test "token containment follows case and exact boundaries" {
  assert_true(@moonnut.str_contains_token("OL OB LB", "OB"))
  assert_true(@moonnut.str_contains_token("OL  OB", "OB"))
  assert_true(@moonnut.str_contains_token("A B C", "A B"))
  assert_true(@moonnut.str_contains_token("A B C", "B C"))
  assert_true(@moonnut.str_contains_token("A B", "A B"))
  assert_false(@moonnut.str_contains_token("A  B", "A B"))
  assert_false(@moonnut.str_contains_token("XOB", "OB"))
  assert_false(@moonnut.str_contains_token("OL ob", "OB"))
  assert_false(@moonnut.str_contains_token("OL\tOB", "OB"))
  assert_false(@moonnut.str_contains_token("", "OB"))
  assert_false(@moonnut.str_contains_token("OL", ""))
  assert_true(@moonnut.str_contains_token("OB\u0000OL", "OB"))
  assert_false(@moonnut.str_contains_token("OB\u0000OL", "OL"))
}

///|
test "unique token addition preserves status, recursion and capacity" {
  assert_eq(@moonnut.str_add_unique_token("", "OB", capacity=3), {
    value: "O",
    result: 1,
  })
  assert_eq(@moonnut.str_add_unique_token("", "OB", capacity=4), {
    value: "OB",
    result: 1,
  })
  assert_eq(@moonnut.str_add_unique_token("OL", "OB", capacity=6), {
    value: "OL O",
    result: 1,
  })
  assert_eq(@moonnut.str_add_unique_token("OL", "OB", capacity=7), {
    value: "OL OB",
    result: 1,
  })
  assert_eq(@moonnut.str_add_unique_token("OL", "OB", capacity=5), {
    value: "OL",
    result: -1,
  })
  assert_eq(@moonnut.str_add_unique_token("OL", "OL", capacity=1), {
    value: "OL",
    result: 0,
  })
  assert_eq(@moonnut.str_add_unique_token("OL", "", capacity=16), {
    value: "OL",
    result: -2,
  })
  assert_eq(@moonnut.str_add_unique_token("OL", "   ", capacity=16), {
    value: "OL",
    result: -2,
  })
  assert_eq(@moonnut.str_add_unique_token("OL", "OB OB", capacity=16), {
    value: "OL OB",
    result: 1,
  })
  assert_eq(@moonnut.str_add_unique_token("A", "B C", capacity=4), {
    value: "A ",
    result: -1,
  })
  let negative = try {
    ignore(@moonnut.str_add_unique_token("A", "B", capacity=-1))
    false
  } catch {
    @moonnut.InvalidArgument(_) => true
    _ => false
  }
  assert_true(negative)
}

///|
test "token callbacks run in order and reject without changing prior additions" {
  let always_calls : Array[String] = []
  let unique_calls : Array[String] = []
  let accepted = @moonnut.str_add_unique_token(
    "A",
    "B C",
    capacity=16,
    callback_always=(target, _capacity, token) => {
      always_calls.push(target + ":" + token)
      true
    },
    callback_unique=(target, _capacity, token) => {
      unique_calls.push(target + ":" + token)
      true
    },
  )
  assert_eq(accepted, { value: "A B C", result: 1, })
  assert_eq(always_calls, ["A:B", "A B:C"])
  assert_eq(unique_calls, ["A:B", "A B:C"])
  let rejected = @moonnut.str_add_unique_token("A", "B", capacity=16, callback_unique=(
    _,
    _,
    _,
  ) => false)
  assert_eq(rejected, { value: "A", result: -3, })
  let duplicate = @moonnut.str_add_unique_token("A", "A", capacity=16, callback_unique=(
    _,
    _,
    _,
  ) => false)
  assert_eq(duplicate, { value: "A", result: 0, })
}

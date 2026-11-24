///|
test "default connect timeout preserves timeval precision and failed setter state" {
  let settings = @moonnut.DefaultConnectTimeout::new()
  assert_eq(settings.get(), (0L, 0))
  assert_eq(settings.set(Some("  +1.2501239\t")), 0)
  assert_eq(settings.get(), (1L, 250123))
  for text in ["bad", "-1", "1_0", "1e-400", ""] {
    assert_eq(settings.set(Some(text)), -1)
    assert_eq(settings.get(), (1L, 250123))
  }
  assert_eq(settings.set(Some("1.000009")), 0)
  assert_eq(settings.get(), (1L, 8))
  assert_eq(settings.set(None), 0)
  assert_eq(settings.get(), (0L, 0))
}

///|
test "default connect timeout initialization resets and uses the last valid source" {
  let settings = @moonnut.DefaultConnectTimeout::new()
  let init = (cli, config, env_, default_) => {
    settings.init(
      cli_secs?=cli,
      config_secs?=config,
      env_secs=env_,
      default_secs?=default_,
    )
  }
  let ten = Some("10")
  let env_ = Some("0.125")
  let cfg = Some("3.25")
  let bad = Some("bad")
  assert_eq(init(None, None, None, ten), 0)
  assert_eq(settings.get(), (10L, 0))
  assert_eq(init(bad, bad, env_, ten), 0)
  assert_eq(settings.get(), (0L, 125000))
  assert_eq(init(bad, cfg, env_, ten), 0)
  assert_eq(settings.get(), (3L, 250000))
  assert_eq(init(Some("0"), cfg, env_, ten), 0)
  assert_eq(settings.get(), (0L, 0))
  assert_eq(settings.set(Some("7")), 0)
  assert_eq(init(bad, bad, None, None), -1)
  assert_eq(settings.get(), (0L, 0))
  assert_eq(settings.set(Some("7")), 0)
  assert_eq(init(None, None, None, None), 0)
  assert_eq(settings.get(), (0L, 0))
}

///|
test "default connect timeout converts explicitly to supported transport milliseconds" {
  let settings = @moonnut.DefaultConnectTimeout::new()
  assert_eq(settings.to_milliseconds(), 0)
  for (text, ms) in [(".000001", 1), ("1.234999", 1234), ("3600.5", 3600500)] {
    assert_eq(settings.set(Some(text)), 0)
    assert_eq(settings.to_milliseconds(), ms)
  }
  assert_eq(settings.set(Some("2147484")), 0)
  try settings.to_milliseconds() catch {
    @moonnut.NutError::InvalidArgument(_) => ()
    error => raise error
  } noraise {
    _ => fail("expected out-of-range millisecond timeout")
  }
}

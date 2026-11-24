///|
test "upslog options accept the supported single-UPS chain" {
  let opt = parse_options([
    "upslog", "-s", "demo@[::1]:3494", "-l-", "-i0", "-d", "2", "-f", "%VAR ups.status%",
    "-W0.5",
  ]).unwrap()
  assert_eq(opt.targets.length(), 1)
  assert_eq(opt.targets[0].logfile, "-")
  assert_eq(opt.interval, 0L)
  assert_eq(opt.loops, 2L)
  assert_eq(opt.format, "%VAR ups.status%")
  assert_eq(opt.connect_timeout, Some("0.5"))
  assert_eq(opt.targets[0].target.ups, "demo")
  assert_eq(opt.targets[0].target.host, "::1")
  assert_eq(opt.targets[0].target.port, 3494)
}

///|
test "upslog options preserve multi-target order and UPSHOST prefix" {
  let opt = parse_options([
    "upslog", "-m", "alpha@localhost:3493,one.log", "-m", "beta,two.log", "-N", "-s",
    "gamma", "-l", "three.log",
  ]).unwrap()
  assert_eq(opt.targets.map(target => target.target.ups), [
    "alpha", "beta", "gamma",
  ])
  assert_eq(opt.targets.map(target => target.logfile), [
    "one.log", "two.log", "three.log",
  ])
  assert_true(opt.prefix_upshost)
  let wildcard = parse_options(["upslog", "-m", "*@localhost:3493,all.log"]).unwrap()
  assert_eq(wildcard.targets[0].target.ups, "*")
}

///|
test "legacy positional logging keeps the trailing format space" {
  let opt = parse_options(["upslog", "demo", "-", "0", "%VAR ups.status%"]).unwrap()
  assert_eq(opt.targets.length(), 1)
  assert_eq(opt.targets[0].target.ups, "demo")
  assert_eq(opt.targets[0].logfile, "-")
  assert_eq(opt.interval, 0L)
  assert_eq(opt.format, "%VAR ups.status% ")
}

///|
test "upslog options reject malformed tuples and addresses" {
  for
    args in [
      ["upslog", "-m", "demo,one.log,extra"],
      ["upslog", "demo", "-", "-1"],
    ] {
    let rejected = try {
      ignore(parse_options(args))
      false
    } catch {
      CliFailure(_) => true
    }
    assert_true(rejected)
  }
  let missing = try {
    ignore(endpoint("demo@[::1"))
    false
  } catch {
    CliFailure(_) => true
  }
  assert_true(missing)
}

///|
test "outlet snapshots use the variable index even when device ids match" {
  let rows = @moonnut.parse_upsc_snapshot(
    "outlet.4.status: off\noutlet.2.id: 2\noutlet.4.id: 2\noutlet.2.name: 机柜: A\noutlet.4.desc: \noutlet.2.status: on\noutlet.7.desc: Spare\n",
  )
  assert_eq(@moonnut.outlet_snapshots(rows), [
    {
      index: "4",
      id: Some("2"),
      name: None,
      description: Some(""),
      status: Some("off"),
    },
    {
      index: "2",
      id: Some("2"),
      name: Some("机柜: A"),
      description: None,
      status: Some("on"),
    },
    {
      index: "7",
      id: None,
      name: None,
      description: Some("Spare"),
      status: None,
    },
  ])
}

///|
test "outlet snapshots omit ambiguous fields and never infer state from a rating" {
  let rows = @moonnut.parse_upsc_snapshot(
    "outlet.count: 4.00\noutlet.status: on\noutlet.0.status: on\noutlet.1.realpower: 0.00\noutlet.04.id: 02\noutlet.04.status: on\noutlet.04.status: off\noutlet.04.status: on\noutlet.04.protect.status: protected\n",
  )
  assert_eq(@moonnut.outlet_snapshots(rows), [
    {
      index: "04",
      id: Some("02"),
      name: None,
      description: None,
      status: None,
    },
  ])
}

///|
test "load percentages retain the reported UPS or ePDU input source" {
  for
    (name, raw, expected) in [
      ("ups.load", "023.4", Some(23.4)),
      ("ups.load", "105.00", Some(105.0)),
      ("input.load", "025", Some(25.0)),
      ("input.L1.load", "018.0", Some(18.0)),
      ("input.L2.load", "0.00", Some(0.0)),
      ("input.L3.load", "021", Some(21.0)),
      ("ups.load.high", "90", None),
      ("output.L1.power.percent", "38", None),
      ("ups.power", "500", None),
      ("ups.power.nominal", "1000", None),
      ("input.load", "-1", None),
      ("ups.load", "unavailable", None),
      ("ups.load", "NaN", None),
    ] {
    let row : @moonnut.Variable = { name, value: raw, }
    assert_eq(row.load_percent(), expected)
    assert_eq(row.value, raw)
  }
}

///|
test "input line readings keep measured voltage and frequency distinct" {
  for
    (name, raw, expected) in [
      (
        "input.voltage",
        "0230.50",
        Some(@moonnut.InputLineReading::Volts(230.5)),
      ),
      ("input.frequency", "050.00", Some(Hertz(50.0))),
      ("input.voltage", "0.00", Some(Volts(0.0))),
      ("input.L3-L1.voltage", "405.4", Some(Volts(405.4))),
      ("input.bypass.L1-L2.voltage", "398.3", Some(Volts(398.3))),
      ("input.L2-L3.voltage", "404", Some(Volts(404.0))),
      ("input.L1-N.voltage", "231", Some(Volts(231.0))),
      ("input.L2-N.voltage", "232", Some(Volts(232.0))),
      ("input.servicebypass.L3-N.voltage", "0", Some(Volts(0.0))),
      ("input.bypass.frequency", "50.1", Some(Hertz(50.1))),
      ("input.servicebypass.voltage", "233", Some(Volts(233.0))),
      ("input.L1.frequency", "50.1", None),
      ("input.L1.voltage", "231", None),
      ("input.bypass.L1-N.voltage.nominal", "230", None),
      ("output.L1-N.voltage", "231", None),
      ("input.voltage.nominal", "240", None),
      ("input.voltage.minimum", "200", None),
      ("input.frequency.low", "47", None),
      ("output.frequency", "50", None),
      ("input.frequency", "unavailable", None),
      ("input.voltage", "NaN", None),
    ] {
    let row : @moonnut.Variable = { name, value: raw, }
    assert_eq(row.input_line_reading(), expected)
    assert_eq(row.value, raw)
  }
}

///|
test "output voltages keep feed and phase pairs separate" {
  for
    (name, value, expected) in [
      ("output.voltage", "230.0", Some(230.0)),
      ("output.inverter.L1-N.voltage", "0120.00", Some(120.0)),
      ("output.bypass.L1-L2.voltage", "208.5", Some(208.5)),
      ("output.servicebypass.voltage", "0.00", Some(0.0)),
      ("output.L3-L1.voltage", "406.1", Some(406.1)),
      ("output.L1.voltage", "120", None),
      ("output.voltage.nominal", "230", None),
      ("output.inverter.L1-N.voltage.nominal", "120", None),
      ("input.L1-N.voltage", "231.0", None),
      ("output.voltage", "NaN", None),
    ] {
    let row : @moonnut.Variable = { name, value, }
    assert_eq(row.output_voltage_volts(), expected)
  }
}

///|
test "output frequency belongs to the reporting feed" {
  for
    (name, value, expected) in [
      ("output.frequency", "49.0", Some(49.0)),
      ("output.inverter.frequency", "059.90", Some(59.9)),
      ("output.bypass.frequency", "50.00", Some(50.0)),
      ("output.servicebypass.frequency", "0.00", Some(0.0)),
      ("output.L1.frequency", "50", None),
      ("output.frequency.nominal", "60", None),
      ("input.frequency", "50.1", None),
      ("output.frequency", "unavailable", None),
    ] {
    let row : @moonnut.Variable = { name, value, }
    assert_eq(row.output_frequency_hz(), expected)
  }
}

///|
test "battery pack voltage distinguishes measurements from ratings" {
  for
    (name, raw, expected) in [
      (
        "battery.voltage",
        "24.84",
        Some(@moonnut.BatteryVoltageReading::MeasuredVolts(24.84)),
      ),
      ("battery.voltage", "0.00", Some(MeasuredVolts(0.0))),
      ("battery.voltage.nominal", "024", Some(NominalVolts(24.0))),
      ("battery.voltage.cell.min", "3.41", None),
      ("battery.voltage.cell.max", "3.44", None),
      ("battery.voltage.low", "21.52", None),
      ("battery.voltage.high", "26.9", None),
      ("input.voltage", "230.0", None),
      ("battery.voltage", "unknown", None),
      ("battery.voltage.nominal", "NaN", None),
    ] {
    let row : @moonnut.Variable = { name, value: raw, }
    assert_eq(row.battery_voltage_reading(), expected)
  }
}

///|
test "battery charge keeps measured percentages, opaque estimates and thresholds distinct" {
  for
    (name, raw, expected) in [
      (
        "battery.charge",
        "019.50",
        Some(@moonnut.BatteryChargeReading::ReportedPercent(19.5)),
      ),
      ("battery.charge", "0", Some(ReportedPercent(0.0))),
      ("battery.charge.approx", "<85", Some(Approximation("<85"))),
      ("battery.charge.approx", " > 75% ", Some(Approximation(" > 75% "))),
      ("battery.charge.approx", "mid range", Some(Approximation("mid range"))),
      ("battery.charge.low", "020", Some(LowThreshold(20.0))),
      ("battery.charge.warning", "050", Some(WarningThreshold(50.0))),
      ("battery.charge.restart", "30", Some(RestartThreshold(30.0))),
      ("battery.charge", "<85", None),
      ("battery.charge", "NaN", None),
      ("battery.charge.approx", " ", None),
      ("outlet.1.battery.charge.low", "80", None),
    ] {
    let row : @moonnut.Variable = { name, value: raw, }
    assert_eq(row.battery_charge_reading(), expected)
    assert_eq(row.value, raw)
  }
}

///|
test "outlet meters distinguish present current from peaks and limits" {
  for (name, raw, expected) in [
    ("outlet.4.current", "00.19", Some(0.19)),
    ("outlet.1.current", "0.00", Some(0.0)),
    ("outlet.current", "4.2", Some(4.2)),
    ("outlet.0.current", "4.20", Some(4.2)),
    ("outlet.4.current.maximum", "0.56", None),
    ("outlet.4.current.high.warning", "2.50", None),
    ("outlet.4.current.status", "good", None),
    ("outlet.group.4.current", "0.19", None),
    ("input.current", "0.19", None),
    ("outlet.4.current", "unknown", None),
    ("outlet.4.current", "NaN", None),
  ] {
    let row : @moonnut.Variable = { name, value: raw, }
    assert_eq(row.outlet_current_amperes(), expected)
  }
}

///|
test "power readings distinguish current watts and volt-amperes by source" {
  for
    (name, raw, expected) in [
      ("ups.realpower", "00300.50", Some(@moonnut.PowerReading::Watts(300.5))),
      ("ups.power", "00500", Some(VoltAmperes(500.0))),
      ("outlet.1.realpower", "0.00", Some(Watts(0.0))),
      ("outlet.4.power", "46.00", Some(VoltAmperes(46.0))),
      ("outlet.realpower", "28.00", Some(Watts(28.0))),
      ("input.realpower", "12.5", Some(Watts(12.5))),
      ("output.L1.power", "35700", Some(VoltAmperes(35700.0))),
      ("input.bypass.L3.power", "0", Some(VoltAmperes(0.0))),
      ("output.inverter.realpower", "5.25", Some(Watts(5.25))),
      ("ups.power.nominal", "500", None),
      ("ups.load", "40", None),
      ("output.powerfactor", "0.82", None),
      ("outlet.name.power", "2", None),
      ("input.L1-L2.power", "3", None),
      ("ups.L1.power", "8", None),
      ("output.power", "unknown", None),
      ("ups.realpower", "Infinity", None),
    ] {
    let variable : @moonnut.Variable = { name, value: raw, }
    assert_eq(variable.power_reading(), expected)
    assert_eq(variable.value, raw)
  }
}

///|
test "ambient field matching keeps metadata and nested thresholds scoped to the probe" {
  for (name, field, expected) in [
    ("ambient.present", "present", true),
    ("ambient.0.name", "name", true),
    ("ambient.12.present", "present", true),
    ("ambient.2.humidity.high", "humidity.high", true),
    ("ambient.humidity.high", "humidity.high", true),
    ("ambient.2.humidity.high", "humidity", false),
    ("ambient.room.present", "present", false),
    ("ambient.2.present", "2.present", false),
    ("ups.name", "name", false),
    ("ambient.", "", false),
  ] {
    let row : @moonnut.Variable = { name, value: "", }
    assert_eq(row.is_ambient_field(field), expected)
  }
}

///|
test "relative humidity identifies each reported probe and excludes limits" {
  for
    (name, raw, expected) in [
      ("ambient.humidity", "038.8", Some(38.8)),
      ("ambient.0.humidity", "038.8", Some(38.8)),
      ("ambient.12.humidity", "041.50", Some(41.5)),
      ("ambient.3.humidity", "0.00", Some(0.0)),
      ("ambient.4.humidity", "100", Some(100.0)),
      ("ambient.3.humidity.maximum", "60", None),
      ("ambient.3.humidity.high.warning", "70", None),
      ("ambient.3.humidity.status", "warning-low", None),
      ("ambient.3.temperature", "25", None),
      ("ambient.probe.humidity", "30", None),
      ("ambient..humidity", "30", None),
      ("ambient.humidity", "unavailable", None),
      ("ambient.humidity", "NaN", None),
    ] {
    let row : @moonnut.Variable = { name, value: raw, }
    assert_eq(row.relative_humidity_percent(), expected)
    assert_eq(row.value, raw)
  }
}

///|
test "temperature readings are Celsius and identify their source" {
  for
    (name, raw, expected) in [
      ("ups.temperature", "042.70", Some(42.7)),
      ("battery.temperature", "-02.50", Some(-2.5)),
      ("ambient.temperature", "0.00", Some(0.0)),
      ("ambient.0.temperature", " 0.50 ", Some(0.5)),
      ("ambient.2.temperature", "018.125", Some(18.125)),
      ("ambient.2.temperature.high", "35", None),
      ("ambient.probe.temperature", "32", None),
      ("ambient.humidity", "42", None),
      ("ups.temperature", "", None),
      ("battery.temperature", "unavailable", None),
      ("ambient.temperature", "NaN", None),
      ("ambient.temperature", "Infinity", None),
    ] {
    let variable : @moonnut.Variable = { name, value: raw, }
    assert_eq(variable.temperature_celsius(), expected)
    assert_eq(variable.value, raw)
  }
}

///|
test "reported battery runtime keeps cumulative hours and truncates subsecond readings" {
  for
    (reading, clock) in [
      ("0", "00:00:00"),
      ("65", "00:01:05"),
      ("003661.75", "01:01:01"),
      ("90061", "25:01:01"),
      ("360000", "100:00:00"),
      (" +9 ", "00:00:09"),
    ] {
    assert_eq(@moonnut.format_battery_runtime(reading), Some(clock))
  }
  for reading in ["", "unknown", "-1", "1.5s", "1.", "9223372036854775808"] {
    assert_eq(@moonnut.format_battery_runtime(reading), None)
  }
}

///|
test "UTF-16 snapshot byte order preserves non-BMP values" {
  // The listing is "x: 😀" in either byte order.
  for
    data in [
      b"\xff\xfex\x00:\x00 \x00\x3d\xd8\x00\xde", b"\xfe\xff\x00x\x00:\x00 \xd8\x3d\xde\x00",
    ] {
    let text = @moonnut.decode_upsc_snapshot(data)
    assert_eq(@moonnut.parse_upsc_snapshot(text), [
      { name: "x", value: "😀", },
    ])
  }
}

///|
test "saved upsc rows have the same shape as a live variable listing" {
  let rows = @moonnut.parse_upsc_snapshot(
    "ups.status: OB LB ALARM\r\nups.alarm: Rack: input low  \r\nups.id: \nups.id:  second\n",
  )
  assert_eq(rows.map(row => row.name), [
    "ups.status", "ups.alarm", "ups.id", "ups.id",
  ])
  assert_eq(rows.map(row => row.value), [
    "OB LB ALARM", "Rack: input low  ", "", " second",
  ])
  assert_true(@moonnut.parse_upsc_snapshot("\r\n").is_empty())
}

///|
test "a saved variable listing must be complete enough to parse every row" {
  for bad in ["ups.status: OL\nincomplete row", ": missing name"] {
    let rejected = try {
      ignore(@moonnut.parse_upsc_snapshot(bad))
      false
    } catch {
      @moonnut.NutError::InvalidArgument(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
  assert_eq(
    @moonnut.status_from_upsc_snapshot("ups.status: OL\nunrelated"),
    Some("OL"),
  )
}

///|
test "saved snapshots recognize a UTF-8 BOM only at the start of the file" {
  let mark = "\u{FEFF}"
  let data = mark + "ups.status: OB\r\nups.id: Rack" + mark + " B\r\n"
  let rows = @moonnut.parse_upsc_snapshot(data)
  assert_eq(rows[0].name, "ups.status")
  assert_eq(rows[1].value, "Rack" + mark + " B")
  assert_eq(@moonnut.status_from_upsc_snapshot(data), Some("OB"))
  assert_eq(
    @moonnut.status_from_upsc_snapshot(
      "ups.id: Rack\n" + mark + "ups.status: OB",
    ),
    None,
  )
  assert_true(@moonnut.parse_upsc_snapshot(mark).is_empty())
}

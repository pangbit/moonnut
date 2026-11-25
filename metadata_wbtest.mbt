///|
async test "descriptions follow NUT byte filtering and preserve ASCII quoting" {
  fixture(
    "UPSDESC lab \"Desk \\\"A\\\" 电源\"\r\n",
    expected="GET UPSDESC lab\n",
    fragmented=true,
    client => assert_eq(client.get_ups_description("lab"), "Desk \"A\" "),
  )
  fixture(
    "DESC lab ups.status \"UPS status\"\n",
    expected="GET DESC lab ups.status\n",
    client => {
      assert_eq(client.get_var_description("lab", "ups.status"), "UPS status")
    },
  )
  fixture(
    "DESC lab ups.status \"Unavailable\"\n",
    expected="GET DESC lab ups.status\n",
    client => {
      assert_eq(client.get_var_description("lab", "ups.status"), "Unavailable")
    },
  )
}

///|
async test "read named UTF-8 device descriptions on one session" {
  let escaped =
    #|UPSDESC rack "机房 \#2 \"B\" C:\\UPS"
  session_fixture(
    [
      ("GET UPSDESC rack", escaped),
      ("GET UPSDESC missing", "ERR UNKNOWN-UPS"),
      ("GET UPSDESC spare", "UPSDESC spare \"\""),
      ("GET UPSDESC unlabeled", "UPSDESC unlabeled \"Unavailable\""),
    ],
    session => {
      assert_eq(
        session.get_ups_description_utf8("rack"),
        "机房 #2 \"B\" C:\\UPS",
      )
      expect_session_error(
        () => ignore(session.get_ups_description_utf8("missing")),
        "UNKNOWN-UPS",
      )
      assert_eq(session.get_ups_description_utf8("spare"), "")
      assert_eq(session.get_ups_description_utf8("unlabeled"), "Unavailable")
    },
  )
}

///|
async test "type metadata preserves multiple unknown and omitted tokens" {
  for
    (suffix, expected_types) in [
      (" RW STRING:32", ["RW", "STRING:32"]),
      (" ENUM NUMBER", ["ENUM", "NUMBER"]),
      (" RW RANGE NUMBER", ["RW", "RANGE", "NUMBER"]),
      (" FUTURE", ["FUTURE"]),
      ("", []),
    ] {
    fixture(
      "TYPE lab ups.status" + suffix + "\n",
      expected="GET TYPE lab ups.status\n",
      client => {
        assert_eq(client.get_var_type("lab", "ups.status"), expected_types)
      },
    )
  }
}

///|
async test "GET scalar readers use the first value and preserve escaped text" {
  let ups = "lab #\"\\1"
  let encoded_ups = "\"lab \\#\\\"\\\\1\""
  let name = "ups.custom label"
  for kind in ["VAR", "UPSDESC", "DESC", "CMDDESC", "NUMLOGINS"] {
    let header = kind +
      " " +
      encoded_ups +
      (if kind == "UPSDESC" || kind == "NUMLOGINS" {
        ""
      } else {
        " \"" + name + "\""
      })
    let value = if kind == "NUMLOGINS" {
      "002"
    } else {
      "\"Desk \\\"A\\\" \\\\ \\#1\""
    }
    fixture(
      header + " " + value + " extra \"more values\"\n",
      expected="GET " + header + "\n",
      client => {
        if kind == "NUMLOGINS" {
          assert_eq(client.get_num_logins(ups), 2)
        } else {
          let text = match kind {
            "VAR" => client.get_var(ups, name)
            "UPSDESC" => client.get_ups_description(ups)
            "DESC" => client.get_var_description(ups, name)
            _ => client.get_command_description(ups, name)
          }
          assert_eq(text, "Desk \"A\" \\ #1")
        }
      },
    )
  }
  fixture(
    "TYPE \"lab UPS\" \"ups.custom label\" RW ENUM FUTURE\n",
    expected="GET TYPE \"lab UPS\" \"ups.custom label\"\n",
    client => {
      assert_eq(client.get_var_type("lab UPS", name), ["RW", "ENUM", "FUTURE"])
    },
  )
}

///|
async test "metadata rejects mismatched identifiers and malformed response shapes" {
  for response in ["UPSDESC other \"Desk UPS\"\n", "UPSDESC lab\n"] {
    fixture(response, expected="GET UPSDESC lab\n", client => {
      let rejected = try {
        ignore(client.get_ups_description("lab"))
        false
      } catch {
        Protocol(_) => true
        err => raise err
      }
      assert_true(rejected)
    })
  }
  for
    response in [
      "DESC other ups.status x\n", "DESC lab other x\n", "DESC lab ups.status\n",
    ] {
    fixture(response, expected="GET DESC lab ups.status\n", client => {
      let rejected = try {
        ignore(client.get_var_description("lab", "ups.status"))
        false
      } catch {
        Protocol(_) => true
        err => raise err
      }
      assert_true(rejected)
    })
  }
  for
    response in [
      "TYPE other ups.status NUMBER\n", "TYPE lab other NUMBER\n", "TYPE lab\n",
      "VAR lab ups.status NUMBER\n",
    ] {
    fixture(response, expected="GET TYPE lab ups.status\n", client => {
      let rejected = try {
        ignore(client.get_var_type("lab", "ups.status"))
        false
      } catch {
        Protocol(_) => true
        err => raise err
      }
      assert_true(rejected)
    })
  }
}

///|
async test "metadata preserves canonical errors and shared response limits" {
  fixture("ERR UNKNOWN-UPS\n", expected="GET UPSDESC missing\n", client => {
    let rejected = try {
      ignore(client.get_ups_description("missing"))
      false
    } catch {
      Server("UNKNOWN-UPS") => true
      err => raise err
    }
    assert_true(rejected)
  })
  fixture("ERR VAR-NOT-SUPPORTED\n", expected="GET DESC lab missing\n", client => {
    let rejected = try {
      ignore(client.get_var_description("lab", "missing"))
      false
    } catch {
      Server("VAR-NOT-SUPPORTED") => true
      err => raise err
    }
    assert_true(rejected)
  })
  fixture(
    "TYPE lab ups.status RW STRING:32\n",
    expected="GET TYPE lab ups.status\n",
    max_line_bytes=16,
    client => {
      let rejected = try {
        ignore(client.get_var_type("lab", "ups.status"))
        false
      } catch {
        LimitExceeded("line") => true
        err => raise err
      }
      assert_true(rejected)
    },
  )
}

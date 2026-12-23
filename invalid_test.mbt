///|
test "reserved tags, misplaced terminators, negative and missing references" {
  for
    wire in [
      b"\x40", b"\x45", b"\x47", b"\x50", b"Z", b"NN", b"Q\x8f", b"Q\x90", b"Q\x91",
      b"Q\x00", b"Q\x49\x7f\xff\xff\xff", b"WQ\x91Z", b"WO\x8fZ", b"O\x90", b"\x60",
      b"\x6f", b"M\x8fZ", b"M\x90Z", b"U\x90Z", b"\x70\x90", b"C\x01A\x90O\x91",
      b"C\x01A\x90\x61", b"C\x01A\x91N\x60", b"C\x00\x90", b"HNZ", b"HZQ\x90", b"MNNZ",
      b"U\x00", b"W", b"X\x8f", b"V\x00\x8f", b"X\x91Z", b"C\x01A\x8f", b"XI\x7f\xff\xff\xff",
      b"C\x01XI\x7f\xff\xff\xff", b"\x7fN", b"A\x00\x00N", b"A\x00\x00S\x00\x00",
      b"R\x00\x00B\x00\x00", b"B\xff\xff", b"S\xff\xff", b"\x33\xff", b"\x37\xff",
    ] {
    reject(wire)
  }
}

///|
test "malformed Unicode, non-scalar values and a split pair" {
  for
    wire in [
      b"\x01\x80", b"\x01\xc0\x80", b"\x01\xc1\x81", b"\x01\xc3a", b"\x01\xe0\x80\x80",
      b"\x01\xed\xa0\x80", b"\x01\xed\xb0\x80", b"\x02\xf0\x80\x80\x80", b"\x02\xf4\x90\x80\x80",
      b"\x02\xf5\x80\x80\x80", b"\x01\xff", b"\x01\xf0\x9f\x8c\x8d", b"R\x00\x01\xf0\x9f\x8c\x8d\x00",
      b"R\x00\x01\xed\xa0\xbc\x01\xed\xbc\x8d",
    ] {
    reject(wire)
  }
}

///|
test "every strict prefix of complete values and RPC frames fails" {
  for
    wire in [
      b"I\x00\x00\x01\x2c", b"J\x00\x00\x00\x00\x00\x00\x00\x01", b"K\x80\x00\x00\x00",
      b"\xc8\x00", b"\xd4\x00\x00", b"\xff\xff", b"\x3c\x00\x00", b"Y\x00\x00\x00\x01",
      b"L\x80\x00\x00\x00\x00\x00\x00\x00", b"\x5d\x00", b"\x5e\x00\x00", b"\x5f\x41\x44\x00\x00",
      b"D\x40\x28\x80\x00\x00\x00\x00\x00", b"R\x00\x01aS\x00\x02\xf0\x9f\x8c\x8d",
      b"A\x00\x01xB\x00\x02yz", b"C\x01X\x91\x01nO\x90H\x01kW\x90ZZ", b"U\x03arrV\x90\x91NZ",
    ] {
    ignore(@hessian.decode(wire))
    for n in 0..<wire.length() {
      reject(wire[:n].to_owned())
    }
  }
  for
    rpc in [
      @hessian.Call("echo", [String("中文🌍")]),
      Reply(List(None, [Int(1)])),
      @hessian.fault("ServiceException", "gone", detail=Int(3)),
    ] {
    let wire = @hessian.encode_message(rpc)
    for n in 0..<wire.length() {
      bad_rpc(wire[:n].to_owned())
    }
  }
}

///|
test "adversarial nesting and long class prefixes do not overflow" {
  reject(b"W".repeat(50000))
  reject(b"\x79".repeat(50000) + b"N")
  reject(b"C\x00\x90".repeat(5000))
  let mut value = @hessian.Value::Null
  for _ in 0..<300 {
    value = List(None, [value])
  }
  try @hessian.encode(value) catch {
    _ => ()
  } noraise {
    _ => fail("excess depth")
  }
}

///|
test "all one- and two-byte inputs either decode completely or raise" {
  for tag in 0..<256 {
    for n in 0..<257 {
      let wire = if n == 256 {
        Bytes::make(1, tag.to_byte())
      } else {
        Bytes::from_array([tag.to_byte(), n.to_byte()])
      }
      try @hessian.decode(wire) catch {
        @hessian.Invalid(pos, _) =>
          assert_true(pos >= 0 && pos <= wire.length())
      } noraise {
        v => ignore(@hessian.decode(@hessian.encode(v)))
      }
    }
  }
}

///|
test "reject incomplete cycles and allow a reference at maximum depth" {
  reject(b"WQ\x90")
  reject(b"HNQ\x90Z@")
  reject(b"C\x01A\x92\x01a\x01b\x60Q\x90")
  let wire = b"\x79".repeat(257) + b"Q\x90"
  let node = @hessian.decode(wire)
  assert_eq(@hessian.encode(node), wire)
  if node is List(_, items) {
    items.clear()
  }
}

///|
test "a class definition before a terminal back edge adds no nesting" {
  let prefix = b"\x79".repeat(257)
  let declaration = b"C\x01X\x90"
  let nodes = @hessian.decode_many(prefix + declaration + b"Q\x90\x60")
  assert_true(nodes is [List(_, _), Object("X", [])])
  assert_eq(
    @hessian.encode_many(nodes),
    prefix + b"Q\x90" + declaration + b"\x60",
  )
  if nodes[0] is List(_, items) {
    items.clear()
  }
  reject(prefix + declaration + b"N")
}

///|
test "custom max_depth allows deeper lists and objects but still rejects excess" {
  for prefix in [b"\x79".repeat(512), b"C\x01X\x91\x01x" + b"\x60".repeat(512)] {
    let wire = prefix + b"N"
    reject(wire)
    let node = @hessian.decode(wire, max_depth=512)
    assert_eq(@hessian.encode(node, max_depth=512), wire)
    try @hessian.encode(node, max_depth=511) catch {
      @hessian.Invalid(_, "nesting too deep") => ()
      _ => fail("expected depth error")
    } noraise {
      _ => fail("writer ignored max_depth")
    }
    try @hessian.decode(wire, max_depth=511) catch {
      @hessian.Invalid(pos, "nesting too deep") =>
        assert_eq(pos, prefix.length())
      _ => fail("expected depth error")
    } noraise {
      _ => fail("reader ignored max_depth")
    }
  }
}

///|
test "max_depth rejects invalid configuration even on empty streams" {
  for limit in [-1, 513, 2147483647] {
    try @hessian.encode_many([], max_depth=limit) catch {
      @hessian.Invalid(0, _) => ()
      _ => fail("wrong offset")
    } noraise {
      _ => fail("invalid writer configuration")
    }
    try @hessian.decode_many(b"", max_depth=limit) catch {
      @hessian.Invalid(0, _) => ()
      _ => fail("wrong offset")
    } noraise {
      _ => fail("invalid reader configuration")
    }
  }
}

///|
test "depth zero permits a root and a back edge across RPC and envelopes" {
  let wire = b"H\x02\x00R\x79Q\x90"
  let msg = @hessian.decode_message(wire, max_depth=0)
  assert_eq(@hessian.encode_message(msg, max_depth=0), wire)
  if msg is Reply(List(_, items)) {
    items.clear()
  }
  let nested = @hessian.Value::List(None, [Null])
  let chunk : @hessian.Chunk = {
    headers: [("x", nested)],
    body: b"",
    footers: [],
  }
  let data = @hessian.encode_envelope("e", [chunk], max_depth=1)
  try @hessian.decode_envelopes(data, max_depth=0) catch {
    @hessian.Invalid(_, "nesting too deep") => ()
    _ => fail("wrong error")
  } noraise {
    _ => fail("envelope ignored depth")
  }
  try @hessian.encode_message(Call("x", [nested]), max_depth=0) catch {
    @hessian.Invalid(_, "nesting too deep") => ()
    _ => fail("wrong error")
  } noraise {
    _ => fail("call ignored depth")
  }
}

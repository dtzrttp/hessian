///|
fn bad_rpc(wire : Bytes) -> Unit raise {
  try @hessian.decode_message(wire) catch {
    @hessian.Invalid(pos, _) => assert_true(pos >= 0 && pos <= wire.length())
  } noraise {
    _ => fail("unexpected RPC success")
  }
}

///|
test "WS fig 3 — declared overloads" {
  assert_eq(@hessian.overload("add", ["int", "int"]), "add_int_int")
  assert_eq(@hessian.overload("add", ["double", "double"]), "add_double_double")
  assert_eq(
    @hessian.overload("add", ["shopping.Cart", "shopping.Item"]),
    "add_shopping.Cart_shopping.Item",
  )
  assert_eq(@hessian.overload_arity("add", 2), "add_2")
  assert_eq(@hessian.overload("hello", []), "hello")
}

///|
test "WS fig 4 — references span call arguments" {
  let prefix = b"H\x02\x00C\x02eq\x92M\x07qa.Bean\x03foo\x9dZQ"
  // The printed 00 is an empty string, not integer zero.
  bad_rpc(prefix + b"\x00")
  let bean : @hessian.Value = Map(Some("qa.Bean"), [(String("foo"), Int(13))])
  let wire = prefix + b"\x90"
  assert_eq(@hessian.encode_message(Call("eq", [bean, bean])), wire)
  guard @hessian.decode_message(wire) is Call("eq", args) else {
    fail("expected eq")
  }
  assert_true(physical_equal(args[0], args[1]))
}

///|
test "WS figs 5, 6 and 13 — add2 and integer result" {
  let call = b"H\x02\x00C\x04add2\x92\x92\x93"
  let reply = b"H\x02\x00R\x95"
  assert_eq(@hessian.encode_message(Call("add2", [Int(2), Int(3)])), call)
  assert_eq(@hessian.encode_message(Reply(Int(5))), reply)
  assert_true(@hessian.decode_message(call) is Call("add2", [Int(2), Int(3)]))
  assert_true(@hessian.decode_message(reply) is Reply(Int(5)))
  assert_eq(@hessian.encode_message(@hessian.decode_message(reply)), reply)
}

///|
test "WS fig 14 — FileNotFoundException fault body" {
  let fields = b"\x04code\x10ServiceException\x07message\x0eFile Not Found\x06detailM\x1djava.io.FileNotFoundExceptionZZ"
  let body = b"FH" + fields
  let wire = b"H\x02\x00" + body
  let error = @hessian.fault(
    "ServiceException",
    "File Not Found",
    detail=Map(Some("java.io.FileNotFoundException"), []),
  )
  assert_eq(@hessian.encode_message(error), wire)
  assert_eq(@hessian.encode_message(@hessian.decode_message(wire)), wire)
  assert_eq(
    @hessian.encode_message(@hessian.decode_message(b"H\x02\x00F" + fields)),
    wire,
  )
  bad_rpc(body)
}

///|
test "invalid RPC versions, counts, tags, fault shapes and trailing payloads" {
  for
    wire in [
      b"", b"H", b"H\x02", b"H\x01\x00R\x95", b"H\x02\x01R\x95", b"c\x01\x00", b"r\x01\x00",
      b"H\x02\x00D", b"H\x02\x00C\x00\x90", b"H\x02\x00CN\x90", b"H\x02\x00C\x01x\x8f",
      b"H\x02\x00C\x01x\x91", b"H\x02\x00C\x01x\x90N", b"H\x02\x00RNN", b"H\x02\x00RQ\x90",
      b"H\x02\x00FHZ", b"H\x02\x00FN", b"H\x02\x00FH\x04codeN\x07message\x00Z",
    ] {
    bad_rpc(wire)
  }
}

///|
test "WS 4.1.1 — reserved methods require explicit protocol handling" {
  let control = @hessian.Call("_hessian_ping", [])
  let wire = b"H\x02\x00C\x0d_hessian_ping\x90"
  bad_rpc(wire)
  try @hessian.encode_message(control) catch {
    _ => ()
  } noraise {
    _ => fail("reserved method accepted as application method")
  }
  assert_eq(@hessian.encode_message(control, allow_reserved=true), wire)
  assert_true(
    @hessian.decode_message(wire, allow_reserved=true)
    is Call("_hessian_ping", []),
  )
  let ordinary = @hessian.Call("read_hessian_value", [])
  assert_true(
    @hessian.decode_message(@hessian.encode_message(ordinary))
    is Call("read_hessian_value", []),
  )
}

///|
test "duplicate fault fields and invalid message types" {
  let prefix = b"H\x02\x00FH\x04code\x10ServiceException\x07message"
  for
    tail in [
      b"\x00\x04code\x01xZ", b"\x00\x07message\x00Z", b"\x00\x06detailN\x06detailNZ",
      b"\x90Z",
    ] {
    bad_rpc(prefix + tail)
    try @hessian.decode_message(prefix + tail, format=Java) catch {
      _ => ()
    } noraise {
      _ => fail("malformed Java fault")
    }
  }
}

///|
test "fault extension fields preserve shared detail values" {
  let wire = b"H\x02\x00FH\x04code\x10ServiceException\x07message\x00\x06detailHZ\x05extraQ\x91Z"
  let fault = @hessian.decode_message(wire)
  guard fault is Fault(Map(None, fields)) else { fail("fault") }
  assert_true(physical_equal(fields[2].1, fields[3].1))
  assert_eq(@hessian.encode_message(fault), wire)
  try @hessian.encode_message(Fault(Int(7))) catch {
    _ => ()
  } noraise {
    _ => fail("non-map fault")
  }
  try @hessian.overload_arity("add", -1) catch {
    _ => ()
  } noraise {
    _ => fail("negative arity")
  }
}

///|
test "all three reference tables span arguments and reset per message" {
  let wire = b"H\x02\x00C\x01m\x94M\x01XZC\x01A\x91\x01x\x60Q\x90O\x90Q\x91\x70\x90"
  guard @hessian.decode_message(wire)
    is Call("m", [first, second, third, List(Some("X"), [])]) else {
    fail("missing arguments")
  }
  guard second is Object("A", [("x", a)]) && third is Object("A", [("x", b)]) else {
    fail("class reference")
  }
  assert_true(physical_equal(first, a) && physical_equal(second, b))
  for suffix in [b"Q\x90", b"\x60", b"\x70\x90"] {
    bad_rpc(b"H\x02\x00R" + suffix)
  }
}

///|
test "fault metadata needs string keys, including extensions" {
  bad_rpc(b"H\x02\x00FH\x04code\x10ServiceException\x07message\x00\x91NZ")
}

///|
test "standard fault codes follow Web Services section 4.4.2" {
  for
    code in [
      "ProtocolException", "NoSuchObjectException", "NoSuchMethodException", "RequireHeaderException",
      "ServiceException",
    ] {
    let wire = @hessian.encode_message(@hessian.fault(code, "x"))
    assert_true(@hessian.decode_message(wire) is Fault(_))
  }
  for code in ["CustomError", " "] {
    let msg = @hessian.fault(code, "x")
    let wire = @hessian.encode_message(msg, format=Java)
    assert_true(@hessian.decode_message(wire, format=Java) is Fault(_))
    bad_rpc(wire)
    try @hessian.encode_message(msg) catch {
      @hessian.Invalid(_, "unknown fault code") => ()
      _ => fail("unexpected error")
    } noraise {
      _ => fail("nonstandard fault code accepted")
    }
  }
}

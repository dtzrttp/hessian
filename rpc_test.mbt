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

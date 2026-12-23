// Captured from org.apache.dubbo:hessian-lite:4.0.5 on OpenJDK 25.
// Reproduce each wire with a fresh Hessian2Output(ByteArrayOutputStream),
// the indicated operation and flush(). No Java dependency is needed here.

///|
// writeDouble(12.25)
test "hessian-lite signed thousandths and draft float32 are ambiguous" {
  let java = b"\x5f\x00\x00\x2f\xda"
  let draft = b"\x5f\x41\x44\x00\x00"
  assert_eq(@hessian.encode(Double(12.25), format=Java), java)
  assert_true(@hessian.decode(java, format=Java) is Double(12.25))
  guard @hessian.decode(java) is Double(tiny) else { fail("expected float32") }
  assert_true(tiny > 0 && tiny < 1.0e-40)
  assert_true(@hessian.decode(draft, format=Java) is Double(1094975.488))
}

///|
// writeString("🌍")
test "hessian-lite encodes two UTF-16 units for one globe" {
  let java = b"\x02\xed\xa0\xbc\xed\xbc\x8d"
  assert_eq(@hessian.encode(String("🌍"), format=Java), java)
  assert_true(@hessian.decode(java, format=Java) is String("🌍"))
  reject(java)
  exact(b"\x02\xf0\x9f\x8c\x8d", String("🌍"))
}

///|
// call("echo", new Object[] {12.25, "🌍"})
test "hessian-lite RPC applies Java format to both arguments" {
  let wire = b"H\x02\x00C\x04echo\x92\x5f\x00\x00\x2f\xda\x02\xed\xa0\xbc\xed\xbc\x8d"
  let call = @hessian.decode_message(wire, format=Java)
  assert_true(call is Call("echo", [Double(12.25), String("🌍")]))
  assert_eq(@hessian.encode_message(call, format=Java), wire)
  bad_rpc(wire)
}

///|
// writeFault("ServiceException", "", null)
test "hessian-lite empty fault message is a string" {
  let wire = b"H\x02\x00FH\x04code\x10ServiceException\x07message\x00Z"
  let decoded = @hessian.decode_message(wire, format=Java)
  assert_true(decoded is Fault(Map(None, [_, (String("message"), String(""))])))
  assert_eq(@hessian.encode_message(decoded, format=Java), wire)
  assert_eq(@hessian.encode_message(@hessian.decode_message(wire)), wire)
}

///|
// writeFault("ServiceException", null, null)
test "hessian-lite fault without an exception message preserves the null" {
  let wire = b"H\x02\x00FH\x04code\x10ServiceException\x07messageNZ"
  bad_rpc(wire)
  let decoded = @hessian.decode_message(wire, format=Java)
  assert_true(decoded is Fault(Map(None, [_, (String("message"), Null)])))
  assert_eq(@hessian.encode_message(decoded, format=Java), wire)
  try @hessian.encode_message(decoded) catch {
    _ => ()
  } noraise {
    _ => fail("null message outside Java mode")
  }
}

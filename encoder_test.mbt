///|
test "minimal widths and signed payloads" {
  assert_eq(
    @hessian.encode_many([
      Null,
      Bool(true),
      Bool(false),
      Int(-17),
      Long(-9),
      Double(-129),
      Date(-60000),
    ]),
    b"NTF\xc7\xef\xf7\xf7\x5e\xff\x7fK\xff\xff\xff\xff",
  )
  assert_eq(@hessian.encode(Double(12.25)), b"\x5f\x41\x44\x00\x00")
  assert_eq(
    @hessian.encode(Double(12.25), format=Java),
    b"\x5f\x00\x00\x2f\xda",
  )
  assert_eq(
    @hessian.encode(Double(12.25), compact=false),
    b"D\x40\x28\x80\x00\x00\x00\x00\x00",
  )
}

///|
test "recursive and distinct empty nodes" {
  let children = []
  let loop_node : @hessian.Value = List(None, children)
  children.push(loop_node)
  assert_eq(
    @hessian.encode_many([loop_node, List(None, []), List(None, []), loop_node]),
    b"\x79Q\x90\x78\x78Q\x90",
  )
  children.clear()
}

///|
fn main raise {
  let fields = []
  let node : @hessian.Value = Object("Node", fields)
  fields.push(("next", node))
  let bytes = @hessian.encode(List(None, [node, node]))
  fields.clear()
  guard @hessian.decode(bytes) is List(_, [first, second]) &&
    first is Object(_, links) else {
    fail("unexpected graph")
  }
  println(
    "shared = \{physical_equal(first,second)}, cycle = \{physical_equal(first,links[0].1)}",
  )
  links.clear()
}

///|
test "typed and untyped list forms can be mixed and share map types" {
  let a : @hessian.Value = List(Some("T"), [Int(1)])
  let b : @hessian.Value = Variable(Some("T"), [Int(1)])
  vector(b"V\x01T\x91\x91", a)
  exact(b"\x71\x01T\x91", a)
  exact(b"U\x01T\x91Z", b)
  vector(b"X\x91\x91", List(None, [Int(1)]))
  exact(b"\x79\x91", List(None, [Int(1)]))
  exact(b"W\x91Z", Variable(None, [Int(1)]))
  let stream = b"U\x01T\x91ZM\x90Z\x71\x90\x91"
  assert_eq(@hessian.encode_many([b, Map(Some("T"), []), a]), stream)
  assert_eq(@hessian.encode_many(@hessian.decode_many(stream)), stream)
  let eight = b"N".repeat(8)
  exact(b"X\x98" + eight, List(None, Array::make(8, Null)))
  exact(b"V\x00\x98" + eight, List(Some(""), Array::make(8, Null)))
  for size in 0..<8 {
    let items = Array::make(size, @hessian.Value::Null)
    exact(
      Bytes::make(1, (0x70 + size).to_byte()) + b"\x01T" + b"N".repeat(size),
      List(Some("T"), items),
    )
    exact(
      Bytes::make(1, (0x78 + size).to_byte()) + b"N".repeat(size),
      List(None, items),
    )
  }
}

///|
test "class slots 0 through 15, full index 16, and independent type IDs" {
  let values = [ for i in 0..<17 => @hessian.Object("C" + i.to_string(), []) ]
  let wire = @hessian.encode_many(values)
  let decoded = @hessian.decode_many(wire)
  assert_eq(decoded.length(), 17)
  assert_eq(@hessian.encode_many(decoded), wire)
  assert_true(wire.has_suffix(b"C\x03C15\x90\x6fC\x03C16\x90O\xa0"))
  let mixed = b"C\x01A\x90C\x01B\x90M\x01XZ\x61\x60\x70\x90Q\x92"
  let nodes = @hessian.decode_many(mixed)
  assert_true(
    nodes
    is [
      Map(Some("X"), _),
      Object("B", _),
      Object("A", _),
      List(Some("X"), _),
      _,
    ],
  )
  assert_true(physical_equal(nodes[2], nodes[4]))
  let repeated = @hessian.decode_many(b"M\x01TZM\x01TZ\x70\x91")
  assert_true(repeated[2] is List(Some("T"), _))
}

///|
test "map and list back edges survive graph round trips" {
  let wire = b"W\x79Q\x90H\x01xQ\x91\x01yQ\x92ZQ\x92Z"
  let node = @hessian.decode(wire)
  guard node is Variable(None, [List(_, child), Map(_, entries), shared]) else {
    fail("graph")
  }
  assert_true(physical_equal(child[0], node))
  assert_true(physical_equal(entries[1].1, shared))
  assert_eq(@hessian.encode(node), wire)
  child.clear()
  entries.clear()
}

///|
test "reference indices survive promotion, collisions and back edges" {
  let items = []
  let root : @hessian.Value = List(None, items)
  // Equal shallow hashes must never coalesce distinct nodes.
  for _ in 0..<64 {
    items.push(Object("Same", [("x", Int(7))]))
  }
  for i in 0..<64 {
    items.push(items[i])
  }
  items.push(root)
  let wire = @hessian.encode(root)
  items.clear()
  let decoded = @hessian.decode(wire)
  guard decoded is List(_, xs) else { fail("expected list") }
  for i in 0..<64 {
    assert_true(physical_equal(xs[i], xs[64 + i]))
    if i > 0 {
      assert_false(physical_equal(xs[i], xs[i - 1]))
    }
  }
  assert_true(physical_equal(xs[128], decoded))
  assert_eq(@hessian.encode(decoded), wire)
  xs.clear()
}

///|
test "class indices survive promotion and reuse of earlier ordered fields" {
  let nodes : Array[@hessian.Value] = [
    for i in 0..<48 => Object(i.to_string(), [("x", Int(i)), ("y", Null)])
  ]
  nodes.push(Object("0", [("x", Int(1)), ("y", Null)]))
  nodes.push(Object("47", [("x", Int(2)), ("y", Null)]))
  nodes.push(Object("0", [("y", Null), ("x", Int(3))]))
  let wire = @hessian.encode_many(nodes)
  assert_true(
    wire.has_suffix(b"\x60\x91NO\xbf\x92NC\x010\x92\x01y\x01xO\xc8\x30N\x93"),
  )
  assert_eq(@hessian.encode_many(@hessian.decode_many(wire)), wire)
}

///|
test "class keys include field order and content equality is not identity" {
  let wire = b"C\x01X\x91\x01a\x60NC\x01X\x91\x01b\x61N\x60NQ\x90"
  let nodes = @hessian.decode_many(wire)
  assert_false(physical_equal(nodes[0], nodes[2]))
  assert_true(physical_equal(nodes[0], nodes[3]))
  assert_eq(@hessian.encode_many(nodes), wire)
}

///|
test "map and list type indices remain shared beyond 16 names" {
  let values : Array[@hessian.Value] = [
    for i in 0..<64 => Map(Some("T" + i.to_string()), [])
  ]
  values.push(List(Some("T0"), []))
  values.push(Variable(Some("T63"), []))
  let data = @hessian.encode_many(values)
  assert_true(data.has_suffix(b"\x70\x90U\xc8\x3fZ"))
  assert_eq(@hessian.encode_many(@hessian.decode_many(data)), data)
}

///|
test "wide integer encodings work for counts and all three indices" {
  let zero = b"I\x00\x00\x00\x00"
  let wire = b"V\x01TI\x00\x00\x00\x00M" +
    zero +
    b"ZC\x01A\xc8\x01\x01xO" +
    zero +
    b"Q\xd4\x00\x01Q" +
    zero
  let nodes = @hessian.decode_many(wire)
  guard nodes
    is [
      List(Some("T"), []),
      Map(Some("T"), []),
      Object("A", [("x", map)]),
      list,
    ] else {
    fail("references")
  }
  assert_true(physical_equal(map, nodes[1]) && physical_equal(list, nodes[0]))
  let full = @hessian.encode_many(nodes, compact=false)
  assert_eq(
    @hessian.encode_many(@hessian.decode_many(full), compact=false),
    full,
  )
}

///|
test "large maps with heterogeneous keys and a shared cycle" {
  let nodes : Array[@hessian.Value] = [
    for i in 0..<32 => List(None, [Int(i)])
  ]
  let entries = []
  let m : @hessian.Value = Map(None, entries)
  entries.push((Date(-60000), Long(5)))
  entries.push((Binary(b"abc"), Double(12.25)))
  entries.push((Bool(true), m))
  nodes.push(m)
  nodes.push(m)
  let data = @hessian.encode_many(nodes)
  entries.clear()
  let copy = @hessian.decode_many(data)
  guard copy[32] is Map(_, fields) else { fail("map") }
  assert_true(
    physical_equal(copy[32], copy[33]) && physical_equal(copy[32], fields[2].1),
  )
  assert_eq(@hessian.encode_many(copy), data)
  fields.clear()
}

///|
test "string-keyed records remain distinct when the index grows" {
  let records = [
    for i in 0..<128 => {
      @hessian.Map(None, [(String("id"), String(i.to_string()))])
    }
  ]
  records.push(records[127])
  let copy = @hessian.decode_many(@hessian.encode_many(records))
  assert_false(physical_equal(copy[0], copy[127]))
  assert_true(physical_equal(copy[127], copy[128]))
}

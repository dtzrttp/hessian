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
test "reference indices survive equal contents and back edges" {
  let items = []
  let root : @hessian.Value = List(None, items)
  // Equal contents must never coalesce distinct nodes.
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

///|
test "wide batches preserve late IDs, equal siblings and reverse references" {
  let rows : Array[@hessian.Value] = []
  for i in 0..<4096 {
    let a = ("a", @hessian.Value::Int(7))
    let b = ("b", @hessian.Value::Int(1))
    let c = ("c", @hessian.Value::Int(0))
    let id = ("id", @hessian.Value::Int(i))
    rows.push(Object("Row", [a, b, c, id]))
    rows.push(Object("Row", [a, b, c, id, ("z", Null)]))
    rows.push(Object("Row", [a, b, c, ("id", Int(0))]))
  }
  let n = rows.length()
  for i in 0..<n {
    rows.push(rows[n - 1 - i])
  }
  let wire = @hessian.encode_many(rows)
  let copy = @hessian.decode_many(wire)
  for i in 0..<n {
    guard copy[i] is Object("Row", fields) && fields[3].1 is Int(id) else {
      fail("missing ID")
    }
    assert_eq(id, if i % 3 == 2 { 0 } else { i / 3 })
    assert_true(physical_equal(copy[i], copy[2 * n - 1 - i]))
    if i >= 3 {
      assert_false(physical_equal(copy[i], copy[i - 3]))
    }
  }
  assert_eq(@hessian.encode_many(rows), wire)
}

///|
test "different wrappers around one array retain separate reference IDs" {
  let xs : Array[@hessian.Value] = [Int(0)]
  let fixed : @hessian.Value = List(None, xs)
  let variable : @hessian.Value = Variable(None, xs)
  let other : @hessian.Value = List(None, xs)
  xs.push(fixed)
  let view = xs[:]
  let data = @hessian.encode_many([
    fixed, variable, other, other, fixed, variable,
  ])
  assert_eq(data, b"\x7a\x90Q\x90W\x90Q\x90Z\x7a\x90Q\x90Q\x92Q\x90Q\x91")
  xs[0] = Null
  assert_true(view[0] is Null)
  xs.clear()
}

///|
test "encoding failures leave graph contents and reference order intact" {
  let fields : Array[(String, @hessian.Value)] = [("x", Int(0))]
  let entries : Array[(@hessian.Value, @hessian.Value)] = [(Null, Int(1))]
  let empty : Array[@hessian.Value] = []
  let nodes : Array[@hessian.Value] = [
    Object("X", fields),
    Map(None, entries),
    List(None, empty),
  ]
  let expected = @hessian.encode_many(nodes)
  nodes.push(List(None, [List(None, [Null])]))
  try @hessian.encode_many(nodes, max_depth=1) catch {
    @hessian.Invalid(_, _) => ()
  } noraise {
    _ => fail("expected depth error")
  }
  assert_true(
    fields is [("x", Int(0))] && entries is [(Null, Int(1))] && empty.is_empty(),
  )
  assert_eq(@hessian.encode_many(nodes[:3]), expected)
}

///|
test "moving an ID past a constant prefix does not collapse lookup performance" {
  let early : Array[@hessian.Value] = []
  let late : Array[@hessian.Value] = []
  for i in 0..<8192 {
    let a = ("a", @hessian.Value::Int(1))
    let b = ("b", @hessian.Value::Int(2))
    let c = ("c", @hessian.Value::Int(3))
    let id = ("id", @hessian.Value::Int(i))
    early.push(Object("Row", [id, a, b, c]))
    late.push(Object("Row", [a, b, c, id]))
  }
  // Compare identical work on this machine, with ample room for GC and jitter.
  fn fastest(rows : Array[@hessian.Value]) -> Double raise {
    let size = @hessian.encode_many(rows).length()
    let mut best = 1.0e30
    for _ in 0..<4 {
      let start = @bench.monotonic_clock_start()
      let wire = @hessian.encode_many(rows)
      let elapsed = @bench.monotonic_clock_end(start)
      assert_eq(wire.length(), size)
      if elapsed < best {
        best = elapsed
      }
    }
    best
  }
  let first = fastest(early)
  let last = fastest(late)
  assert_true(
    last <= 12.0 * first + 1000.0,
    msg="first=\{first}us last=\{last}us",
  )
}

///|
test "empty payloads preserve capacity and views of cleared arrays" {
  let empty : Array[@hessian.Value] = []
  let cap = empty.capacity()
  let cleared : Array[@hessian.Value] = [String("kept")]
  let view = cleared[:]
  cleared.clear()
  let a : @hessian.Value = List(None, empty)
  let b : @hessian.Value = List(None, cleared)
  assert_eq(@hessian.encode_many([a, b, a, b]), b"\x78\x78Q\x90Q\x91")
  assert_eq(empty.capacity(), cap)
  assert_true(view[0] is String("kept"))
}

///|
test "shared payloads stay readable as envelope headers and footers" {
  let fields : Array[(String, @hessian.Value)] = [("v", Int(42))]
  let empty : Array[(String, @hessian.Value)] = []
  let chunk : @hessian.Chunk = {
    headers: [("a", Object("A", fields)), ("b", Object("B", empty))],
    body: b"",
    footers: fields,
  }
  let again : @hessian.Chunk = { headers: empty, body: b"", footers: fields, }
  let data = @hessian.encode_envelope("e", [chunk, again])
  let (_, chunks) = @hessian.decode_envelope(data)
  assert_true(chunks[0].footers is [("v", Int(42))])
  assert_true(
    chunks[1].headers.is_empty() && chunks[1].footers is [("v", Int(42))],
  )
  assert_true(fields is [("v", Int(42))] && empty.is_empty())
}

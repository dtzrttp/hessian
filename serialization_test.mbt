///|
/// Compare acyclic fixtures without calling either codec. Graph tests use
/// physical identity instead of structural recursion.
fn check_plain(
  actual : @hessian.Value,
  expected : @hessian.Value,
) -> Unit raise {
  match (actual, expected) {
    (Null, Null) => ()
    (Bool(a), Bool(b)) => assert_eq(a, b)
    (Int(a), Int(b)) => assert_eq(a, b)
    (Long(a), Long(b)) | (Date(a), Date(b)) => assert_eq(a, b)
    (Double(a), Double(b)) =>
      assert_eq(a.reinterpret_as_int64(), b.reinterpret_as_int64())
    (String(a), String(b)) => assert_eq(a, b)
    (Binary(a), Binary(b)) => assert_eq(a, b)
    (List(t, a), List(u, b)) | (Variable(t, a), Variable(u, b)) => {
      assert_true(t == u)
      assert_eq(a.length(), b.length())
      for i, v in a {
        check_plain(v, b[i])
      }
    }
    (Map(t, a), Map(u, b)) => {
      assert_true(t == u)
      assert_eq(a.length(), b.length())
      for i, entry in a {
        check_plain(entry.0, b[i].0)
        check_plain(entry.1, b[i].1)
      }
    }
    _ => fail("unexpected Hessian value type")
  }
}

///|
/// Preserve the printed wire form, including non-minimal widths.
fn vector(wire : Bytes, value : @hessian.Value) -> Unit raise {
  let decoded = @hessian.decode(wire)
  check_plain(decoded, value)
  let expected = @hessian.encode(value)
  assert_eq(@hessian.encode(decoded), expected)
  assert_eq(
    @hessian.encode(decoded, compact=false),
    @hessian.encode(value, compact=false),
  )
}

///|
fn exact(wire : Bytes, value : @hessian.Value) -> Unit raise {
  assert_eq(@hessian.encode(value), wire)
  vector(wire, value)
}

///|
fn reject(wire : Bytes) -> Unit raise {
  try @hessian.decode(wire) catch {
    @hessian.Invalid(pos, _) => assert_true(pos >= 0 && pos <= wire.length())
  } noraise {
    _ => fail("unexpected value")
  }
}

///|
test "serialization figs 3, 5, 22 — binary, boolean, null" {
  exact(b"\x20", Binary(b""))
  exact(b"\x23\x01\x02\x03", Binary(b"\x01\x02\x03"))
  let tail = Bytes::make(4096, 0xaa)
  exact(b"B\x10\x00" + tail, Binary(tail))
  let part = Bytes::make(1024, 0x55)
  // Fig 3 prints 'b' (a short object in fig 31), not the 2.0 chunk tag 'A'.
  reject(b"b\x04\x00" + part)
  vector(b"A\x04\x00" + part + b"B\x10\x00" + tail, Binary(part + tail))
  exact(b"T", Bool(true))
  exact(b"F", Bool(false))
  exact(b"N", Null)
}

///|
test "serialization figs 7–8 — UTC timestamps" {
  exact(b"J\x00\x00\x00\xd0\x4b\x92\x84\xb8", Date(894621091000L))
  // Preserve the actual minutes in fig 8. Its printed 1998 caption disagrees.
  exact(b"K\x4b\x92\x0b\xa0", Date(76071745920000L))
  exact(b"K\x00\xe3\x83\x8f", Date(894621060000L))
}

///|
test "serialization fig 10 — doubles" {
  exact(b"\x5b", Double(0))
  exact(b"\x5c", Double(1))
  vector(b"\x5d\x00", Double(0))
  exact(b"\x5d\x80", Double(-128))
  exact(b"\x5d\x7f", Double(127))
  vector(b"\x5e\x00\x00", Double(0))
  exact(b"\x5e\x80\x00", Double(-32768))
  exact(b"\x5e\x7f\xff", Double(32767))
  let full = b"D\x40\x28\x80\x00\x00\x00\x00\x00"
  vector(full, Double(12.25))
  assert_eq(@hessian.encode(Double(12.25), compact=false), full)
}

///|
test "serialization fig 12 — integers" {
  exact(b"\x90", Int(0))
  exact(b"\x80", Int(-16))
  exact(b"\xbf", Int(47))
  vector(b"\xc8\x00", Int(0))
  exact(b"\xc0\x00", Int(-2048))
  exact(b"\xc7\x00", Int(-256))
  exact(b"\xcf\xff", Int(2047))
  vector(b"\xd4\x00\x00", Int(0))
  exact(b"\xd0\x00\x00", Int(-262144))
  exact(b"\xd7\xff\xff", Int(262143))
  vector(b"I\x00\x00\x00\x00", Int(0))
  vector(b"I\x00\x00\x01\x2c", Int(300))
}

///|
test "serialization figs 14–16 — lists and a shared type" {
  let ints : @hessian.Value = List(Some("[int"), [Int(0), Int(1)])
  vector(b"V\x04[int\x92\x90\x91", ints)
  exact(b"W\x90\x91Z", Variable(None, [Int(0), Int(1)]))
  let wire = b"\x72\x04[int\x90\x91\x73\x90\x92\x93\x94"
  assert_eq(
    @hessian.encode_many([ints, List(Some("[int"), [Int(2), Int(3), Int(4)])]),
    wire,
  )
  assert_eq(@hessian.encode_many(@hessian.decode_many(wire)), wire)
}

///|
test "serialization fig 18 — longs" {
  exact(b"\xe0", Long(0))
  exact(b"\xd8", Long(-8))
  exact(b"\xef", Long(15))
  vector(b"\xf8\x00", Long(0))
  exact(b"\xf0\x00", Long(-2048))
  exact(b"\xf7\x00", Long(-256))
  exact(b"\xff\xff", Long(2047))
  vector(b"\x3c\x00\x00", Long(0))
  exact(b"\x38\x00\x00", Long(-262144))
  exact(b"\x3f\xff\xff", Long(262143))
  // Fig 18 reuses L for two widths. Figs 1 and 31 reserve L for 8 bytes.
  reject(b"L\x00\x00\x00\x00")
  reject(b"L\x00\x00\x01\x2c")
  vector(b"Y\x00\x00\x00\x00", Long(0))
  vector(b"Y\x00\x00\x01\x2c", Long(300))
  vector(b"L\x00\x00\x00\x00\x00\x00\x01\x2c", Long(300))
}

///|
test "serialization figs 20–21 — maps" {
  exact(
    b"H\x91\x03fee\xa0\x03fie\xc9\x00\x03foeZ",
    Map(None, [
      (Int(1), String("fee")),
      (Int(16), String("fie")),
      (Int(256), String("foe")),
    ]),
  )
  vector(
    b"M\x13com.caucho.test.Car\x05color\x0aaquamarine\x05model\x06Beetle\x07mileageI\x00\x01\x00\x00Z",
    Map(Some("com.caucho.test.Car"), [
      (String("color"), String("aquamarine")),
      (String("model"), String("Beetle")),
      (String("mileage"), Int(65536)),
    ]),
  )
}

///|
test "serialization figs 24–25 — classes, mixed object forms and enum identity" {
  let car = b"C\x0bexample.Car\x92\x05color\x05model"
  let cars = @hessian.decode_many(
    car + b"O\x90\x03red\x08corvette\x60\x05green\x05civic",
  )
  assert_true(
    cars
    is [
      Object(
        "example.Car",
        [("color", String("red")), ("model", String("corvette"))],
      ),
      Object(
        "example.Car",
        [("color", String("green")), ("model", String("civic"))],
      ),
    ],
  )
  assert_eq(
    @hessian.encode_many(cars),
    car + b"\x60\x03red\x08corvette\x60\x05green\x05civic",
  )
  // Fig 25 counts 11 units for a 13-unit name and inserts an extra index.
  reject(
    b"C\x0bexample.Color\x91\x04name\x60\x03RED\x60\x90\x05GREEN\x60\x04BLUEQ\x91",
  )
  let colors = b"C\x0dexample.Color\x91\x04name\x60\x03RED\x60\x05GREEN\x60\x04BLUEQ\x91"
  let nodes = @hessian.decode_many(colors)
  assert_eq(nodes.length(), 4)
  assert_true(physical_equal(nodes[1], nodes[3]))
  assert_eq(@hessian.encode_many(nodes), colors)
}

///|
test "serialization fig 27 — circular linked list" {
  let def = b"C\x0aLinkedList\x92\x04head\x04tail"
  // Lowercase o is class 15, undefined here.
  reject(def + b"o\x90\x91Q\x90")
  let node = @hessian.decode(def + b"O\x90\x91Q\x90")
  guard node is Object("LinkedList", fields) else {
    fail("expected linked list")
  }
  assert_true(fields[0] is ("head", Int(1)))
  assert_true(physical_equal(node, fields[1].1))
  assert_eq(@hessian.encode(node), def + b"\x60\x91Q\x90")
  fields.clear()
}

///|
test "serialization fig 29 — UTF-8 and chunk boundaries" {
  exact(b"\x00", String(""))
  exact(b"\x05hello", String("hello"))
  exact(b"\x01\xc3\x83", String("Ã"))
  vector(b"S\x00\x05hello", String("hello"))
  vector(b"R\x00\x07hello, \x05world", String("hello, world"))
}

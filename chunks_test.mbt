///|
test "string and binary length transitions" {
  let strings : Array[(Int32, Bytes)] = [
    (0, b"\x00"),
    (31, b"\x1f"),
    (32, b"\x30\x20"),
    (255, b"\x30\xff"),
    (256, b"\x31\x00"),
    (512, b"\x32\x00"),
    (1023, b"\x33\xff"),
    (1024, b"S\x04\x00"),
    (65535, b"S\xff\xff"),
  ]
  for pair in strings {
    let (n, header) = pair
    exact(header + b"a".repeat(n), String("a".repeat(n)))
  }
  let binary : Array[(Int32, Bytes)] = [
    (0, b"\x20"),
    (15, b"\x2f"),
    (16, b"\x34\x10"),
    (255, b"\x34\xff"),
    (256, b"\x35\x00"),
    (512, b"\x36\x00"),
    (1023, b"\x37\xff"),
    (1024, b"B\x04\x00"),
    (65535, b"B\xff\xff"),
  ]
  for pair in binary {
    let (n, header) = pair
    let data = Bytes::make(n, 0xff)
    exact(header + data, Binary(data))
  }
  vector(b"\x30\x01x", String("x"))
  vector(b"\x34\x01x", Binary(b"x"))
  vector(b"A\x00\x00A\x00\x01a\x21b", Binary(b"ab"))
  vector(b"R\x00\x00R\x00\x01a\x30\x01b", String("ab"))
}

///|
test "UTF-16 lengths keep pairs intact in both formats" {
  exact(b"\x03\xe4\xb8\xad\xf0\x9f\x8c\x8d", String("中🌍"))
  let s = "a".repeat(65534) + "🌍z"
  let wire = b"R\xff\xfe" + b"a".repeat(65534) + b"\x03\xf0\x9f\x8c\x8dz"
  exact(wire, String(s))
  let java = b"R\x7f\xff" +
    b"a".repeat(32767) +
    b"\x03\xed\xa0\xbc\xed\xbc\x8dz"
  let text = "a".repeat(32767) + "🌍z"
  assert_eq(@hessian.encode(String(text), format=Java), java)
  guard @hessian.decode(java, format=Java) is String(x) else { fail("string") }
  assert_eq(x, text)
  reject(java)
  for
    bad in [
      b"R\x00\x01\xed\xa0\xbc\x01\xed\xbc\x8d", b"\x02\xed\xa0\xbca", b"\x01\xed\xbc\x8d",
    ] {
    try @hessian.decode(bad, format=Java) catch {
      _ => ()
    } noraise {
      _ => fail("unpaired surrogate")
    }
  }
}

///|
test "multi-chunk binary and Java buffer boundaries" {
  let data = Bytes::makei(131071, i => i.to_byte())
  let wire = b"A\xff\xff" +
    data[:65535].to_owned() +
    b"A\xff\xff" +
    data[65535:131070].to_owned() +
    b"\x21\xfe"
  exact(wire, Binary(data))
  let java = b"A\x1f\xfd" + b"x".repeat(8189) + b"\x21x"
  assert_eq(@hessian.encode(Binary(b"x".repeat(8190)), format=Java), java)
  vector(java, Binary(b"x".repeat(8190)))
}

///|
test "Java thousandths and standard IEEE single occupy the same tag" {
  assert_true(
    @hessian.decode(b"\x5f\xff\xff\xff\x83", format=Java) is Double(-0.125),
  )
  assert_true(@hessian.decode(b"\x5f\x41\x44\x00\x00") is Double(12.25))
  assert_eq(
    @hessian.encode(Double(-0.125), format=Java),
    b"\x5f\xff\xff\xff\x83",
  )
  assert_true(
    @hessian.decode_message(b"H\x02\x00R\x5f\x00\x00\x2f\xda", format=Java)
    is Reply(Double(12.25)),
  )
}

///|
test "ASCII fast path preserves mixed UTF-8 and byte offsets" {
  for n in [63, 64, 65, 128] {
    let text = "x".repeat(n)
    let ascii = b"x".repeat(n)
    let tag = Bytes::from_array([0x30, n.to_byte()])
    let mixed = Bytes::from_array([0x30, (n + 3).to_byte()]) +
      ascii +
      b"\xe4\xb8\xad\xf0\x9f\x8c\x8d"
    exact(mixed, String(text + "中🌍"))
    let first = Bytes::from_array([0x52, 0, n.to_byte()]) + ascii
    vector(first + tag + ascii, String(text + text))
    vector(first + mixed, String(text + text + "中🌍"))
    vector(first + b"\x00", String(text))
    let malformed = tag + b"x".repeat(n - 1) + b"\xff"
    try @hessian.decode(malformed) catch {
      @hessian.Invalid(offset, _) => assert_eq(offset, n + 1)
    } noraise {
      _ => fail("invalid UTF-8 at end of ASCII prefix")
    }
  }
}

///|
test "empty binary fragments still require a final chunk" {
  vector(b"A\x00\x00\x20", Binary(b""))
  vector(b"A\x00\x01aA\x00\x00\x20", Binary(b"a"))
  reject(b"A\x00\x00")
  reject(b"A\x00\x01aB\x00\x02b")
}

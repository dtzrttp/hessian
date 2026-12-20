///|
test "integer widths at every transition" {
  let cases : Array[(Int32, Bytes)] = [
    (-2147483648, b"I\x80\x00\x00\x00"),
    (-262145, b"I\xff\xfb\xff\xff"),
    (-2049, b"\xd3\xf7\xff"),
    (-17, b"\xc7\xef"),
    (48, b"\xc8\x30"),
    (2048, b"\xd4\x08\x00"),
    (262144, b"I\x00\x04\x00\x00"),
    (2147483647, b"I\x7f\xff\xff\xff"),
  ]
  for pair in cases {
    exact(pair.1, Int(pair.0))
    assert_true(@hessian.decode(pair.1) is Int(n) && n == pair.0)
  }
  for b in 0x80..<0xc0 {
    assert_true(
      @hessian.decode(Bytes::make(1, b.to_byte())) is Int(n) && n == b - 0x90,
    )
  }
}

///|
test "long widths, non-minimal zeros and sign extension" {
  let cases : Array[(Int64, Bytes)] = [
    (-9223372036854775808L, b"L\x80\x00\x00\x00\x00\x00\x00\x00"),
    (-2147483649L, b"L\xff\xff\xff\xff\x7f\xff\xff\xff"),
    (-2147483648L, b"Y\x80\x00\x00\x00"),
    (-262145L, b"Y\xff\xfb\xff\xff"),
    (-2049L, b"\x3b\xf7\xff"),
    (-9L, b"\xf7\xf7"),
    (16L, b"\xf8\x10"),
    (2048L, b"\x3c\x08\x00"),
    (262144L, b"Y\x00\x04\x00\x00"),
    (2147483647L, b"Y\x7f\xff\xff\xff"),
    (2147483648L, b"L\x00\x00\x00\x00\x80\x00\x00\x00"),
    (9223372036854775807L, b"L\x7f\xff\xff\xff\xff\xff\xff\xff"),
  ]
  for pair in cases {
    exact(pair.1, Long(pair.0))
    assert_true(@hessian.decode(pair.1) is Long(n) && n == pair.0)
  }
  for b in 0xd8..<0xf0 {
    assert_true(
      @hessian.decode(Bytes::make(1, b.to_byte())) is Long(n) &&
      n == (b - 0xe0).to_int64(),
    )
  }
  for
    wire in [
      b"\xe0", b"\xf8\x00", b"\x3c\x00\x00", b"Y\x00\x00\x00\x00", b"L\x00\x00\x00\x00\x00\x00\x00\x00",
    ] {
    assert_true(@hessian.decode(wire) is Long(0))
  }
}

///|
test "date minute bounds, millisecond fallback and negatives" {
  exact(b"K\x80\x00\x00\x00", Date(-128849018880000L))
  exact(b"K\x7f\xff\xff\xff", Date(128849018820000L))
  exact(b"J\xff\xff\xff\xff\xff\xff\xff\xff", Date(-1))
  for
    ms in [
      -128849018940000L, 128849018880000L, -9223372036854775808L, 9223372036854775807L,
    ] {
    let data = @hessian.encode(Date(ms))
    assert_eq(data.length(), 9)
    assert_true(@hessian.decode(data) is Date(n) && n == ms)
  }
  vector(b"J\x00\x00\x00\x00\x00\x00\x00\x00", Date(0))
}

///|
test "IEEE doubles retain signed zero, infinity, subnormals and NaN" {
  for
    bits in [
      0L, -9223372036854775808L, 1L, 0x7ff0000000000000L, 0x7ff8000000000000L, 0x400921fb54442d18L,
    ] {
    let x = bits.reinterpret_as_double()
    for compact in [true, false] {
      let bytes = @hessian.encode(Double(x), compact~)
      guard @hessian.decode(bytes) is Double(y) else { fail("double") }
      assert_eq(y.reinterpret_as_int64(), bits)
    }
  }
  for
    wire in [
      b"\x5c", b"\x5d\x01", b"\x5e\x00\x01", b"\x5f\x3f\x80\x00\x00", b"D\x3f\xf0\x00\x00\x00\x00\x00\x00",
    ] {
    assert_true(@hessian.decode(wire) is Double(1))
  }
}

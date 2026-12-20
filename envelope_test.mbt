///|
test "WS fig 8 — identity envelope" {
  let wire = b"H\x02\x00E\x06Header\x90\x87R\x05hello\x90Z"
  let (name, chunks) = @hessian.decode_envelope(wire)
  assert_eq(name, "Header")
  assert_eq(chunks[0].body, b"R\x05hello")
  assert_eq(@hessian.encode_envelope(name, chunks), wire)
  assert_true(
    @hessian.decode_message(b"H\x02\x00" + chunks[0].body)
    is Reply(String("hello")),
  )
}

///|
test "WS fig 9 — chunked identity envelope" {
  let prefix = b"H\x02\x00E\x06Header\x90"
  // The printed first packet has eight bytes, the second string has twelve units.
  let printed = prefix + b"\x87C\x05hello\x91\x90\x90\x8d\x05hello, world\x90Z"
  try @hessian.decode_envelope(printed) catch {
    _ => ()
  } noraise {
    _ => fail("bad framing")
  }
  let wire = prefix + b"\x88C\x05hello\x91\x90\x90\x8d\x0chello, world\x90Z"
  let (name, chunks) = @hessian.decode_envelope(wire)
  assert_eq(@hessian.encode_envelope(name, chunks), wire)
  assert_true(
    @hessian.decode_message(b"H\x02\x00" + chunks[0].body + chunks[1].body)
    is Call("hello", [String("hello, world")]),
  )
}

///|
test "WS fig 10 — opaque Deflation framing, ellipsis filled with 4093 bytes" {
  let body = b"\x78\x9c\x4b" + Bytes::make(4093, 0)
  let wire = b"H\x02\x00E\x09Deflation\x90P\x10\x00" + body + b"\x90Z"
  let (name, chunks) = @hessian.decode_envelope(wire)
  assert_eq(name, "Deflation")
  assert_eq(chunks[0].body, body)
  assert_eq(@hessian.encode_envelope(name, chunks), wire)
  bad_rpc(wire)
}

///|
test "packet boundary lengths and metadata" {
  for n in [0, 127, 128, 4095, 4096, 65535, 65536] {
    let data = Bytes::make(n, 0x41)
    let wire = @hessian.encode_envelope("Header", [
      { headers: [("id", Int(7))], body: data, footers: [("ok", Bool(true))], },
    ])
    let (_, parts) = @hessian.decode_envelope(wire)
    assert_eq(parts[0].body, data)
    assert_true(parts[0].headers is [("id", Int(7))])
    assert_true(parts[0].footers is [("ok", Bool(true))])
  }
}

///|
test "empty packet continuations, truncated bodies and invalid final tags" {
  let prefix = b"H\x02\x00E\x01e\x90O\x00\x00"
  let (_, chunks) = @hessian.decode_envelope(prefix + b"O\x00\x01a\x81b\x90Z")
  assert_eq(chunks[0].body, b"ab")
  for tail in [b"", b"P\x01\x00a", b"\x7f\xff", b"Z", b"O\xff\xff"] {
    try @hessian.decode_envelope(prefix + tail) catch {
      _ => ()
    } noraise {
      _ => fail("expected bad packet")
    }
  }
}

///|
test "WS figs 1, 11 and 17 — standalone packets retain boundaries" {
  let head = b"H\x02\x00"
  let framed = head + b"O\x00\x01aO\x00\x01bP\x00\x01c\x80\x70\x01d\x81e"
  let packets = @hessian.decode_packets(framed)
  assert_eq(packets, [b"abc", b"", b"d", b"e"])
  assert_eq(@hessian.encode_packets(packets), head + b"\x83abc\x80\x81d\x81e")
  let large = b"x".repeat(65535)
  let wire = head +
    b"\xff" +
    large[:127].to_owned() +
    b"\x70\x80" +
    large[:128].to_owned() +
    b"\x7f\xff" +
    large[:4095].to_owned() +
    b"P\x10\x00" +
    large[:4096].to_owned() +
    b"O\xff\xff" +
    large +
    b"\x81z"
  let expected = [
    b"x".repeat(127),
    b"x".repeat(128),
    b"x".repeat(4095),
    b"x".repeat(4096),
    large + b"z",
  ]
  assert_eq(@hessian.decode_packets(wire), expected)
  assert_eq(@hessian.encode_packets(expected), wire)
  bad_rpc(wire)
}

///|
test "WS fig 1 — successive envelopes share a header and references" {
  let wire = b"H\x02\x00E\x01a\x91\x01kH\x01v\x91Z\x81N\x90ZE\x01b\x90\x80\x91\x01kQ\x90Z"
  let frames = @hessian.decode_envelopes(wire)
  assert_eq(frames.length(), 2)
  let one = frames[0].1[0]
  let two = frames[1].1[0]
  assert_true(physical_equal(one.headers[0].1, two.footers[0].1))
  assert_eq(@hessian.encode_envelopes(frames), wire)
  try @hessian.decode_envelope(wire) catch {
    _ => ()
  } noraise {
    _ => fail("extra envelope")
  }
  let empty = b"H\x02\x00E\x00ZE\x00Z"
  assert_eq(@hessian.encode_envelopes(@hessian.decode_envelopes(empty)), empty)
}

///|
test "empty sequences, mixed content and broken continuations fail" {
  try @hessian.encode_packets([]) catch {
    _ => ()
  } noraise {
    _ => fail("empty packets")
  }
  try @hessian.encode_envelopes([]) catch {
    _ => ()
  } noraise {
    _ => fail("empty envelopes")
  }
  for
    data in [
      b"", b"H\x02\x00", b"H\x02\x00E\x00Z\x80", b"H\x02\x00\x80E\x00Z", b"H\x02\x00O\x00\x01x",
      b"H\x02\x00\x80P\x00\x01", b"H\x02\x00E\x00ZE", b"H\x02\x01\x80", b"H\x02\x00E\x00\x8fZ",
    ] {
    try @hessian.decode_packets(data) catch {
      _ => ()
    } noraise {
      _ => fail("bad packet stream")
    }
    try @hessian.decode_envelopes(data) catch {
      _ => ()
    } noraise {
      _ => fail("bad envelope stream")
    }
  }
}

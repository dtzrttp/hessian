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

///|
/// Raw framing only. The application owns any payload transformations.
pub(all) struct Chunk {
  headers : Array[(String, Value)]
  body : Bytes
  footers : Array[(String, Value)]
}

///|
fn Reader::packet(self : Reader) -> Bytes raise WireError {
  let out = @buffer.Buffer()
  for ;; {
    let tag = self.byte()
    let size = match tag {
      0x4f | 0x50 => self.short()
      0x70..<=0x7f => ((tag - 0x70) << 8) + self.byte()
      0x80..<=0xff => tag - 0x80
      _ => raise Invalid(self.pos - 1, "expected packet")
    }
    if size > self.data.length() - self.pos {
      raise Invalid(self.pos, "short packet")
    }
    out.write_bytesview(self.data[self.pos:self.pos + size])
    self.pos += size
    if tag != 0x4f {
      break
    }
  }
  out.to_bytes()
}

///|
fn Reader::headers(self : Reader) -> Array[(String, Value)] raise WireError {
  let n = self.count()
  [
    for _ in 0..<n => (self.string(), self.value(0))
  ]
}

///|
pub fn decode_envelope(
  data : Bytes,
  format~ : Format = Standard,
) -> (String, Array[Chunk]) raise WireError {
  read_frame(data, format, r => {
    r.version()
    guard r.byte() == 0x45 else { raise Invalid(3, "expected envelope") }
    let name = r.string()
    let chunks = []
    while r.peek() != 0x5a {
      let headers = r.headers()
      let body = r.packet()
      let footers = r.headers()
      chunks.push(Chunk::{ headers, body, footers, })
    }
    r.pos += 1
    (name, chunks)
  })
}

///|
fn Writer::headers(
  self : Writer,
  pairs : Array[(String, Value)],
) -> Unit raise WireError {
  self.integer(pairs.length())
  for pair in pairs {
    self.string(pair.0)
    self.value(pair.1, 0)
  }
}

///|
pub fn encode_envelope(
  name : String,
  chunks : ArrayView[Chunk],
  format~ : Format = Standard,
) -> Bytes raise WireError {
  let w = writer(format, true)
  w.out.write_bytesview(b"H\x02\x00E")
  w.string(name)
  for chunk in chunks {
    w.headers(chunk.headers)
    let mut start = 0
    let data = chunk.body
    while data.length() - start > 65535 {
      w.out.write_bytesview(b"O\xff\xff")
      w.out.write_bytesview(data[start:start + 65535])
      start += 65535
    }
    let n = data.length() - start
    if n < 128 {
      w.byte(0x80 + n)
    } else if n < 4096 {
      w.byte(0x70 + (n >> 8))
      w.byte(n)
    } else {
      w.byte(0x50)
      w.out.write_uint16_be(n.to_uint16())
    }
    w.out.write_bytesview(data[start:])
    w.headers(chunk.footers)
  }
  w.byte(0x5a)
  w.out.to_bytes()
}

///|
/// Raw framing only. The application owns any payload transformations.
pub(all) struct Chunk {
  headers : Array[(String, Value)]
  body : Bytes
  footers : Array[(String, Value)]
}

///|
fn Reader::packet(self : Reader) -> Bytes raise WireError {
  self.chunks(0x4f, tag => {
    match tag {
      0x4f | 0x50 => self.short()
      0x70..<=0x7f => ((tag - 0x70) << 8) + self.byte()
      0x80..<=0xff => tag - 0x80
      _ => raise Invalid(self.pos - 1, "expected packet")
    }
  })
}

///|
fn Reader::headers(self : Reader) -> Array[(String, Value)] raise WireError {
  let n = self.count()
  [
    for _ in 0..<n => (self.string(), self.value(0))
  ]
}

///|
fn Writer::packet(w : Writer, data : Bytes) -> Unit {
  let mut start = 0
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
}

///|
/// Emit one version header followed by one or more opaque packets.
pub fn encode_packets(packets : ArrayView[Bytes]) -> Bytes raise WireError {
  guard !packets.is_empty() else { raise Invalid(3, "expected packet") }
  let w = message_writer(Standard, 0)
  for packet in packets {
    w.packet(packet)
  }
  w.out.to_bytes()
}

///|
/// Join continuation chunks while retaining boundaries between packets.
pub fn decode_packets(data : Bytes) -> Array[Bytes] raise WireError {
  read_frame(data, Standard, 0, r => {
    r.version()
    let packets = [r.packet()]
    while r.pos < data.length() {
      packets.push(r.packet())
    }
    packets
  })
}

///|
fn Writer::headers(
  self : Writer,
  pairs : Array[(String, Value)],
) -> Unit raise WireError {
  // A header array may also be the payload of an earlier object.
  let slot = self.objects.get(marker_index(self.objects, pairs, p => p.1))
  let n = if slot is Some(s) { s.length() } else { pairs.length() }
  self.integer(n)
  for i in 0..<n {
    let pair = if i == 0 && slot is Some(s) { s.at(0) } else { pairs[i] }
    self.string(pair.0)
    self.value(pair.1, 0)
  }
}

///|
fn Reader::envelope(r : Reader) -> (String, Array[Chunk]) raise WireError {
  guard r.byte() == 0x45 else { raise Invalid(r.pos - 1, "expected envelope") }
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
}

///|
fn Writer::envelope(
  w : Writer,
  name : String,
  chunks : ArrayView[Chunk],
) -> Unit raise WireError {
  w.byte(0x45)
  w.string(name)
  for chunk in chunks {
    w.headers(chunk.headers)
    w.packet(chunk.body)
    w.headers(chunk.footers)
  }
  w.byte(0x5a)
}

///|
/// Read exactly one envelope, rejecting trailing data.
pub fn decode_envelope(
  data : Bytes,
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
) -> (String, Array[Chunk]) raise WireError {
  read_frame(data, format, max_depth, r => {
    r.version()
    r.envelope()
  })
}

///|
pub fn encode_envelope(
  name : String,
  chunks : ArrayView[Chunk],
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
) -> Bytes raise WireError {
  let w = message_writer(format, max_depth)
  defer w.restore()
  w.envelope(name, chunks)
  w.out.to_bytes()
}

///|
/// A sequence has a single version header and shares the reference tables.
pub fn decode_envelopes(
  data : Bytes,
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
) -> Array[(String, Array[Chunk])] raise WireError {
  read_frame(data, format, max_depth, r => {
    r.version()
    let envelopes = [r.envelope()]
    while r.pos < data.length() {
      envelopes.push(r.envelope())
    }
    envelopes
  })
}

///|
pub fn encode_envelopes(
  envelopes : ArrayView[(String, Array[Chunk])],
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
) -> Bytes raise WireError {
  guard !envelopes.is_empty() else { raise Invalid(3, "expected envelope") }
  let w = message_writer(format, max_depth)
  defer w.restore()
  for entry in envelopes {
    w.envelope(entry.0, entry.1)
  }
  w.out.to_bytes()
}

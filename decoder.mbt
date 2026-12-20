///|
priv struct Reader {
  data : Bytes
  mut pos : Int32
  format : Format
  refs : Array[Value]
  classes : Array[(String, Array[String])]
  types : Array[String]
}

///|
fn reader(data : Bytes, format : Format) -> Reader {
  { data, pos: 0, format, refs: [], classes: [], types: [], }
}

///|
fn Reader::peek(self : Reader) -> Int32 raise WireError {
  guard self.pos < self.data.length() else {
    raise Invalid(self.pos, "unexpected end")
  }
  self.data[self.pos].to_int()
}

///|
fn Reader::byte(self : Reader) -> Int32 raise WireError {
  let b = self.peek()
  self.pos += 1
  b
}

///|
fn Reader::short(self : Reader) -> Int32 raise WireError {
  (self.byte() << 8) | self.byte()
}

///|
fn Reader::word(self : Reader) -> Int32 raise WireError {
  (self.short() << 16) | self.short()
}

///|
fn Reader::wide(self : Reader) -> Int64 raise WireError {
  let high = self.word().to_int64()
  (high << 32) | (self.word().to_int64() & 0xffffffffL)
}

///|
fn Reader::integer(self : Reader) -> Int32 raise WireError {
  match self.byte() {
    0x80..<=0xbf as b => b - 0x90
    0xc0..<=0xcf as b => ((b - 0xc8) << 8) + self.byte()
    0xd0..<=0xd7 as b => ((b - 0xd4) << 16) + self.short()
    0x49 => self.word()
    _ => raise Invalid(self.pos - 1, "expected integer")
  }
}

///|
/// Each item takes at least one byte. Never allocate from an unchecked count.
fn Reader::count(self : Reader) -> Int32 raise WireError {
  let n = self.integer()
  guard n >= 0 && n <= self.data.length() - self.pos else {
    raise Invalid(self.pos, "invalid length")
  }
  n
}

///|
/// Discard back edges on failure. A rejected graph has no caller to
/// break its cycles on reference-counted backends.
fn[T] read_frame(
  data : Bytes,
  format : Format,
  read : (Reader) -> T raise WireError,
) -> T raise WireError {
  let r = reader(data, format)
  errdefer (for node in r.refs {
    match node {
      List(_, items) | Variable(_, items) => items.clear()
      Map(_, pairs) => pairs.clear()
      Object(_, fields) => fields.clear()
      _ => ()
    }
  })
  let result = read(r)
  if r.pos != data.length() {
    raise Invalid(r.pos, "trailing bytes")
  }
  result
}

///|
fn Reader::binary(self : Reader) -> Bytes raise WireError {
  let out = @buffer.Buffer()
  for ;; {
    let tag = self.byte()
    let size = match tag {
      0x20..<=0x2f => tag - 0x20
      0x34..<=0x37 => ((tag - 0x34) << 8) + self.byte()
      0x41 | 0x42 => self.short()
      _ => raise Invalid(self.pos - 1, "expected binary chunk")
    }
    if size > self.data.length() - self.pos {
      raise Invalid(self.pos, "truncated binary")
    }
    out.write_bytesview(self.data[self.pos:self.pos + size])
    self.pos += size
    if tag != 0x41 {
      break
    }
  }
  out.to_bytes()
}

///|
fn Reader::continuation(self : Reader) -> Int32 raise WireError {
  let b = self.byte()
  guard b is (0x80..<=0xbf) else {
    raise Invalid(self.pos - 1, "invalid UTF-8 continuation")
  }
  b & 63
}

///|
fn Reader::point(self : Reader) -> Int32 raise WireError {
  let b = self.byte()
  match b {
    0..<=127 => b
    0xc2..<=0xdf => ((b & 31) << 6) | self.continuation()
    0xe0..<=0xef => {
      let n = ((b & 15) << 12) |
        (self.continuation() << 6) |
        self.continuation()
      if n < 0x800 {
        raise Invalid(self.pos - 3, "overlong UTF-8")
      }
      n
    }
    0xf0..<=0xf4 => {
      let n = ((b & 7) << 18) |
        (self.continuation() << 12) |
        (self.continuation() << 6) |
        self.continuation()
      guard n is (0x10000..<=0x10ffff) else {
        raise Invalid(self.pos - 4, "invalid UTF-8 scalar")
      }
      n
    }
    _ => raise Invalid(self.pos - 1, "invalid UTF-8 prefix")
  }
}

///|
fn Reader::string(self : Reader) -> String raise WireError {
  let out = StringBuilder()
  for ;; {
    let tag = self.byte()
    let mut left = match tag {
      0..<=31 => tag
      0x30..<=0x33 => ((tag - 0x30) << 8) + self.byte()
      0x52 | 0x53 => self.short()
      _ => raise Invalid(self.pos - 1, "expected string chunk")
    }
    while left > 0 {
      let mut n = self.point()
      if self.format == Java && n is (0xd800..<=0xdbff) && left >= 2 {
        let low = self.point()
        guard low is (0xdc00..<=0xdfff) else {
          raise Invalid(self.pos, "missing low surrogate")
        }
        n = 0x10000 + ((n - 0xd800) << 10) + low - 0xdc00
      }
      left -= if n > 0xffff { 2 } else { 1 }
      if left < 0 || n is (0xd800..<=0xdfff) {
        raise Invalid(self.pos, "split or invalid surrogate")
      }
      guard n.to_char() is Some(c) else {
        raise Invalid(self.pos, "invalid character")
      }
      out.write_char(c)
    }
    if tag != 0x52 {
      break
    }
  }
  out.to_string()
}

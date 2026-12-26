///|
// The root is at depth zero. Bound recursive calls even for untrusted limits.
fn check_depth_limit(max_depth : Int32) -> Unit raise WireError {
  guard max_depth >= 0 && max_depth <= 512 else {
    raise Invalid(0, "max_depth must be between 0 and 512")
  }
}

///|
/// Encode one self-contained Hessian value. Disable compact forms for
/// peers that require full-width scalars and explicit lengths.
/// Use format=Java for hessian-lite. max_depth counts from zero (0..512).
pub fn encode(
  value : Value,
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
  compact~ : Bool = true,
) -> Bytes raise WireError {
  let w = writer(format, compact, max_depth)
  defer w.restore()
  w.value(value, 0)
  w.out.to_bytes()
}

///|
/// Encode consecutive values with shared value, type and class tables.
pub fn encode_many(
  values : ArrayView[Value],
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
  compact~ : Bool = true,
) -> Bytes raise WireError {
  let w = writer(format, compact, max_depth)
  defer w.restore()
  for v in values {
    w.value(v, 0)
  }
  w.out.to_bytes()
}

///|
fn Writer::value(
  self : Writer,
  value : Value,
  depth : Int32,
) -> Unit raise WireError {
  match value {
    List(t, items) | Variable(t, items) => {
      guard self.enter(value, depth, self.lists, items, x => x, x => x)
        is Some(xs) else {
        return
      }
      let stream = value is Variable(_, _)
      let short = self.compact && xs.length() <= 7
      let typed = t is Some(_)
      if stream {
        self.byte(if typed { 0x55 } else { 0x57 })
      } else if short {
        self.byte((if typed { 0x70 } else { 0x78 }) + xs.length())
      } else {
        self.byte(if typed { 0x56 } else { 0x58 })
      }
      if t is Some(name) {
        self.type_name(name)
      }
      if !stream && !short {
        self.integer(xs.length())
      }
      for i in 0..<xs.length() {
        self.value(xs.at(i), depth + 1)
      }
      if stream {
        self.byte(0x5a)
      }
    }
    Map(t, items) => {
      guard self.enter(value, depth, self.maps, items, p => p.1, x => (Null, x))
        is Some(pairs) else {
        return
      }
      if t is Some(name) {
        self.byte(0x4d)
        self.type_name(name)
      } else {
        self.byte(0x48)
      }
      for i in 0..<pairs.length() {
        let pair = pairs.at(i)
        self.value(pair.0, depth + 1)
        self.value(pair.1, depth + 1)
      }
      self.byte(0x5a)
    }
    Object(name, items) => {
      guard self.enter(value, depth, self.objects, items, p => p.1, x => ("", x))
        is Some(fields) else {
        return
      }
      let id = self.definition(name, fields)
      if self.compact && id < 16 {
        self.byte(0x60 + id)
      } else {
        self.byte(0x4f)
        self.integer(id)
      }
      for i in 0..<fields.length() {
        self.value(fields.at(i).1, depth + 1)
      }
    }
    _ if depth > self.max_depth =>
      raise Invalid(self.out.length(), "nesting too deep")
    Null => self.byte(0x4e)
    Bool(b) => self.byte(if b { 0x54 } else { 0x46 })
    Int(i) => self.integer(i)
    Long(n) => self.long(n)
    Double(d) => self.double(d)
    Date(ms) => self.date(ms)
    String(s) => self.string(s)
    Binary(b) => self.binary(b)
  }
}

///|
/// Decode exactly one value. A trailing byte is an error.
/// Select format=Java for hessian-lite before decoding, since the 0x5f
/// payload cannot identify the dialect. max_depth counts from zero (0..512).
pub fn decode(
  data : Bytes,
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
) -> Value raise WireError {
  read_frame(data, format, max_depth, r => r.value(0))
}

///|
/// Decode a stream whose values share the same three reference tables.
pub fn decode_many(
  data : Bytes,
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
) -> Array[Value] raise WireError {
  read_frame(data, format, max_depth, r => {
    let values = []
    while r.pos < data.length() {
      values.push(r.value(0))
    }
    values
  })
}

///|
fn Reader::value(self : Reader, depth : Int32) -> Value raise WireError {
  while self.peek() == 0x43 {
    self.pos += 1
    self.definition()
  }
  let tag = self.peek()
  if depth > self.max_depth && tag != 0x51 {
    raise Invalid(self.pos, "nesting too deep")
  }
  match tag {
    0..<=31 | 0x30..<=0x33 | 0x52 | 0x53 => return String(self.string())
    0x20..<=0x2f | 0x34..<=0x37 | 0x41 | 0x42 => return Binary(self.binary())
    0x49 | 0x80..<=0xd7 => return Int(self.integer())
    _ => self.pos += 1
  }
  match tag {
    0x4e => Null
    0x46 | 0x54 => Bool(tag == 0x54)
    0x4a => Date(self.wide())
    0x4b => Date(self.word().to_int64() * 60000)
    0xd8..<=0xef => Long((tag - 0xe0).to_int64())
    0xf0..<=0xff => Long((((tag - 0xf8) << 8) + self.byte()).to_int64())
    0x38..<=0x3f => Long((((tag - 0x3c) << 16) + self.short()).to_int64())
    0x59 => Long(self.word().to_int64())
    0x4c => Long(self.wide())
    0x44 => Double(self.wide().reinterpret_as_double())
    0x5b => Double(0)
    0x5c => Double(1)
    0x5d => Double((self.byte() << 24 >> 24).to_double())
    0x5e => Double((self.short() << 16 >> 16).to_double())
    0x5f => {
      let bits = self.word()
      Double(
        match self.format {
          Standard => Float::reinterpret_from_int(bits).to_double()
          Java => bits.to_double() * 0.001
        },
      )
    }
    0x51 => {
      let id = self.integer()
      guard self.refs.get(id) is Some(value) else {
        raise Invalid(self.pos, "unknown value reference")
      }
      value
    }
    0x4f => self.instance(self.integer(), depth)
    0x60..<=0x6f => self.instance(tag - 0x60, depth)
    0x48 | 0x4d => {
      let t = if tag == 0x4d { Some(self.type_name()) } else { None }
      let pairs = []
      let node = Value::Map(t, pairs)
      self.refs.push(node)
      while self.peek() != 0x5a {
        let key = self.value(depth + 1)
        pairs.push((key, self.value(depth + 1)))
      }
      self.pos += 1
      node
    }
    0x55..<=0x58 | 0x70..<=0x7f => {
      let t = if tag is (0x55 | 0x56 | 0x70..<=0x77) {
        Some(self.type_name())
      } else {
        None
      }
      let stream = tag == 0x55 || tag == 0x57
      let items = []
      let node = if stream {
        Value::Variable(t, items)
      } else {
        Value::List(t, items)
      }
      self.refs.push(node)
      if stream {
        while self.peek() != 0x5a {
          items.push(self.value(depth + 1))
        }
        self.pos += 1
      } else {
        let size = if tag >= 0x70 { tag & 7 } else { self.count() }
        for _ in 0..<size {
          items.push(self.value(depth + 1))
        }
      }
      node
    }
    _ => raise Invalid(self.pos - 1, "reserved or unexpected tag")
  }
}

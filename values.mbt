///|
/// Encode one self-contained Hessian value. Disable compact forms for
/// peers that require full-width scalars and explicit lengths.
pub fn encode(
  value : Value,
  format~ : Format = Standard,
  compact~ : Bool = true,
) -> Bytes raise WireError {
  encode_many([value], format~, compact~)
}

///|
/// Encode consecutive values with shared value, type and class tables.
pub fn encode_many(
  values : ArrayView[Value],
  format~ : Format = Standard,
  compact~ : Bool = true,
) -> Bytes raise WireError {
  let w = writer(format, compact)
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
    List(_, _) | Variable(_, _) | Map(_, _) | Object(_, _) =>
      if self.seen(value) {
        return
      }
    _ => ()
  }
  if depth > 256 {
    raise Invalid(self.out.length(), "nesting too deep")
  }
  match value {
    Null => self.byte(0x4e)
    Bool(b) => self.byte(if b { 0x54 } else { 0x46 })
    Int(i) => self.integer(i)
    Long(n) => self.long(n)
    Double(d) => self.double(d)
    Date(ms) => self.date(ms)
    String(s) => self.string(s)
    Binary(b) => self.binary(b)
    List(t, xs) | Variable(t, xs) => {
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
      for x in xs {
        self.value(x, depth + 1)
      }
      if stream {
        self.byte(0x5a)
      }
    }
    Map(t, pairs) => {
      if t is Some(name) {
        self.byte(0x4d)
        self.type_name(name)
      } else {
        self.byte(0x48)
      }
      for pair in pairs {
        self.value(pair.0, depth + 1)
        self.value(pair.1, depth + 1)
      }
      self.byte(0x5a)
    }
    Object(name, fields) => {
      let id = self.definition(name, fields)
      if self.compact && id < 16 {
        self.byte(0x60 + id)
      } else {
        self.byte(0x4f)
        self.integer(id)
      }
      for field in fields {
        self.value(field.1, depth + 1)
      }
    }
  }
}

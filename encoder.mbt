///|
priv struct Writer {
  out : @buffer.Buffer
  format : Format
  max_depth : Int32
  compact : Bool
  mut next_ref : Int32
  cleared : Array[(Value, Int32)]
  lists : Array[Slot[Value]]
  maps : Array[Slot[(Value, Value)]]
  objects : Array[Slot[(String, Value)]]
  types : Index[String]
  classes : Index[(String, Array[String])]
}

///|
fn writer(
  format : Format,
  compact : Bool,
  max_depth : Int32,
) -> Writer raise WireError {
  check_depth_limit(max_depth)
  {
    out: @buffer.Buffer(),
    format,
    compact,
    max_depth,
    next_ref: 0,
    cleared: [],
    lists: [],
    maps: [],
    objects: [],
    types: Index(),
    classes: Index(),
  }
}

///|
fn Writer::byte(self : Writer, n : Int32) -> Unit {
  self.out.write_byte(n.to_byte())
}

///|
fn Writer::integer(self : Writer, n : Int32) -> Unit {
  if self.compact && n >= -16 && n <= 47 {
    self.byte(n + 0x90)
  } else if self.compact && n >= -2048 && n <= 2047 {
    self.byte(0xc8 + (n >> 8))
    self.byte(n)
  } else if self.compact && n >= -262144 && n <= 262143 {
    self.byte(0xd4 + (n >> 16))
    self.out.write_uint16_be(n.to_uint16())
  } else {
    self.byte(0x49)
    self.out.write_int_be(n)
  }
}

///|
fn Writer::long(self : Writer, n : Int64) -> Unit {
  let i = n.to_int()
  if !self.compact || i.to_int64() != n {
    self.byte(0x4c)
    self.out.write_int64_be(n)
  } else if i >= -8 && i <= 15 {
    self.byte(0xe0 + i)
  } else if i >= -2048 && i <= 2047 {
    self.byte(0xf8 + (i >> 8))
    self.byte(i)
  } else if i >= -262144 && i <= 262143 {
    self.byte(0x3c + (i >> 16))
    self.out.write_uint16_be(i.to_uint16())
  } else {
    self.byte(0x59)
    self.out.write_int_be(i)
  }
}

///|
fn Writer::double(self : Writer, x : Double) -> Unit {
  if self.compact {
    if x.reinterpret_as_int64() == 0 {
      self.byte(0x5b)
      return
    }
    if x == 1 {
      self.byte(0x5c)
      return
    }
    if x != 0 && x >= -32768 && x <= 32767 && x.to_int().to_double() == x {
      if x >= -128 && x <= 127 {
        self.byte(0x5d)
        self.byte(x.to_int())
      } else {
        self.byte(0x5e)
        self.out.write_uint16_be(x.to_int().to_uint16())
      }
      return
    }
    if self.format == Standard && Float::from_double(x).to_double() == x {
      self.byte(0x5f)
      self.out.write_float_be(Float::from_double(x))
      return
    }
    let scaled = x * 1000
    if self.format == Java &&
      x != 0 &&
      scaled >= -2147483648.0 &&
      scaled <= 2147483647.0 &&
      scaled.to_int().to_double() * 0.001 == x {
      self.byte(0x5f)
      self.out.write_int_be(scaled.to_int())
      return
    }
  }
  self.byte(0x44)
  self.out.write_double_be(x)
}

///|
fn Writer::date(self : Writer, ms : Int64) -> Unit {
  let minutes = ms / 60000
  if self.compact && ms % 60000 == 0 && minutes.to_int().to_int64() == minutes {
    self.byte(0x4b)
    self.out.write_int_be(minutes.to_int())
  } else {
    self.byte(0x4a)
    self.out.write_int64_be(ms)
  }
}

///|
fn Writer::chunk(
  self : Writer,
  len : Int32,
  binary~ : Bool,
  last~ : Bool,
) -> Unit {
  if last && self.compact && len < (if binary { 16 } else { 32 }) {
    self.byte(if binary { 0x20 + len } else { len })
  } else if last && self.compact && len < 1024 {
    self.byte((if binary { 0x34 } else { 0x30 }) + (len >> 8))
    self.byte(len)
  } else {
    self.byte((if binary { 0x41 } else { 0x52 }) + last.to_int())
    self.out.write_uint16_be(len.to_uint16())
  }
}

///|
fn Writer::binary(self : Writer, data : Bytes) -> Unit {
  // A fresh hessian-lite output buffer holds 8 KiB including the header.
  let limit = if self.format == Java { 8192 - 3 } else { 65535 }
  let mut start = 0
  while data.length() - start > limit {
    self.chunk(limit, binary=true, last=false)
    self.out.write_bytesview(data[start:start + limit])
    start += limit
  }
  self.chunk(data.length() - start, binary=true, last=true)
  self.out.write_bytesview(data[start:])
}

///|
fn Writer::string(self : Writer, s : String) -> Unit raise WireError {
  let limit = if self.format == Java { 32768 } else { 65535 }
  let mut start = 0
  for ;; {
    let mut count = (s.length() - start).min(limit)
    if count > 0 && s[start + count - 1] is (0xd800..<=0xdbff) {
      if start + count == s.length() {
        raise Invalid(self.out.length(), "unpaired surrogate")
      }
      count -= 1
    }
    let end = start + count
    self.chunk(count, binary=false, last=end == s.length())
    for i = start; i < end; {
      if s[i] < 0x80 {
        self.out.write_byte(s[i].to_byte())
        continue i + 1
      }
      guard s.get_char(i) is Some(ch) else {
        raise Invalid(self.out.length(), "invalid UTF-16")
      }
      if ch.to_int() > 0xffff && self.format == Java {
        for j in i..<(i + 2) {
          let unit = s[j].to_int()
          self.byte(0xed)
          self.byte(0x80 | ((unit >> 6) & 63))
          self.byte(0x80 | (unit & 63))
        }
      } else {
        self.out.write_char_utf8(ch)
      }
      continue i + (if ch.to_int() > 0xffff { 2 } else { 1 })
    }
    if end == s.length() {
      break
    }
    start = end
  }
}

///|
/// Register before descending. Equality by contents would merge distinct
/// nodes and recurse indefinitely on a back edge.
fn Writer::seen(self : Writer, value : Value) -> Bool {
  for i, other in self.refs {
    if physical_equal(value, other) {
      self.byte(0x51)
      self.integer(i)
      return true
    }
  }
  self.refs.push(value)
  false
}

///|
fn Writer::type_name(self : Writer, name : String) -> Unit raise WireError {
  if self.types.get(name) is Some(i) {
    self.integer(i)
  } else {
    self.types[name] = self.types.length()
    self.string(name)
  }
}

///|
fn Writer::definition(
  self : Writer,
  name : String,
  fields : Array[(String, Value)],
) -> Int32 raise WireError {
  let keys = fields.map(pair => pair.0)
  for i, def in self.classes {
    if def.0 == name && def.1 == keys {
      return i
    }
  }
  let i = self.classes.length()
  self.classes.push((name, keys))
  self.byte(0x43)
  self.string(name)
  self.integer(keys.length())
  for key in keys {
    self.string(key)
  }
  i
}

///|
fn Reader::type_name(self : Reader) -> String raise WireError {
  if self.peek() is (0..<=31 | 0x30..<=0x33 | 0x52 | 0x53) {
    let name = self.string()
    self.types.push(name)
    return name
  }
  let id = self.integer()
  guard self.types.get(id) is Some(name) else {
    raise Invalid(self.pos, "unknown type reference")
  }
  name
}

///|
fn Reader::definition(self : Reader) -> Unit raise WireError {
  let name = self.string()
  let n = self.count()
  let keys = [ for _ in 0..<n => self.string() ]
  self.classes.push((name, keys))
}

///|
fn Reader::instance(
  self : Reader,
  id : Int32,
  depth : Int32,
) -> Value raise WireError {
  guard self.classes.get(id) is Some((name, keys)) else {
    raise Invalid(self.pos, "unknown class reference")
  }
  let fields = []
  let node = Value::Object(name, fields)
  self.refs.push(node)
  for key in keys {
    fields.push((key, self.value(depth + 1)))
  }
  node
}

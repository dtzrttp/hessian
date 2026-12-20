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

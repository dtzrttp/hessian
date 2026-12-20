///|
/// Keep singletons inline and defer hashing until a message has more than
/// 16 entries. On promotion, preserve even in-progress parent indices.
priv enum Entries[K] {
  Empty
  Single(K)
  Small(Array[K])
  Large(Map[K, Int32])
}

///|
priv struct Index[K] {
  mut entries : Entries[K]
}

///|
fn[K] Index::Index() -> Index[K] {
  { entries: Empty, }
}

///|
fn[K : Eq + Hash] Index::intern(self : Index[K], key : K) -> (Int32, Bool) {
  let table = match self.entries {
    Empty => {
      self.entries = Single(key)
      return (0, true)
    }
    Single(first) => {
      if key == first {
        return (0, false)
      }
      self.entries = Small([first, key])
      return (1, true)
    }
    Small(items) => {
      for i, item in items {
        if key == item {
          return (i, false)
        }
      }
      let next = items.length()
      if next < 16 {
        items.push(key)
        return (next, true)
      }
      let t : Map[K, Int32] = Map([])
      for i, item in items {
        t[item] = i
      }
      self.entries = Large(t)
      t
    }
    Large(t) => t
  }
  let next = table.length()
  let id = table.get_or_init(key, () => next)
  (id, id == next)
}

///|
/// Keys live only during one synchronous write. Only identity determines
/// equality, including when two nodes have identical fields.
priv struct NodeKey(Value)

///|
impl Eq for NodeKey with fn equal(a, b) {
  physical_equal(a.0, b.0)
}

///|
/// Sample immediate scalars without following edges into another node.
fn hash_scalar(h : Hasher, v : Value) -> Unit {
  match v {
    Int(i) => h.combine_int(i)
    Long(i) | Date(i) => h.combine_int64(i)
    Double(x) => h.combine_double(x)
    Bool(b) => h.combine_bool(b)
    String(s) => h.combine_string(s)
    Binary(b) => h.combine_int(b.length())
    _ => ()
  }
}

///|
impl Hash for NodeKey with fn hash_combine(key, h) {
  match key.0 {
    List(t, xs) | Variable(t, xs) => {
      h.combine(t)
      h.combine_int(xs.length())
      for i in 0..<xs.length().min(3) {
        hash_scalar(h, xs[i])
      }
    }
    Map(t, entries) => {
      h.combine(t)
      h.combine_int(entries.length())
      for i in 0..<entries.length().min(3) {
        hash_scalar(h, entries[i].0)
        hash_scalar(h, entries[i].1)
      }
    }
    Object(name, fields) => {
      h.combine_string(name)
      h.combine_int(fields.length())
      for i in 0..<fields.length().min(3) {
        hash_scalar(h, fields[i].1)
      }
    }
    _ => ()
  }
}

///|
/// Reserve the wire index before descending so a back edge sees its parent.
fn Writer::seen(self : Writer, value : Value) -> Bool {
  let (id, fresh) = self.refs.intern(NodeKey(value))
  if fresh {
    return false
  }
  self.byte(0x51)
  self.integer(id)
  true
}

///|
fn Writer::type_name(self : Writer, name : String) -> Unit raise WireError {
  let (id, fresh) = self.types.intern(name)
  if fresh {
    self.string(name)
  } else {
    self.integer(id)
  }
}

///|
fn Writer::definition(
  self : Writer,
  name : String,
  fields : Array[(String, Value)],
) -> Int32 raise WireError {
  let keys = fields.map(pair => pair.0)
  let (i, fresh) = self.classes.intern((name, keys))
  if !fresh {
    return i
  }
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

///|
/// Type names and class signatures use content equality. Keep small tables inline.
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
/// During a synchronous write, borrow slot zero of each payload array for
/// a direct index. Keep the original item here and restore it on any exit.
/// Separate wrappers can share one array, so only the wrapper decides identity.
priv struct Slot[T] {
  node : Value
  id : Int32
  items : Array[T]
  first : T?
  previous : Int32
}

///|
fn[T] Slot::length(self : Slot[T]) -> Int32 {
  if self.first is None {
    0
  } else {
    self.items.length()
  }
}

///|
fn[T] Slot::at(self : Slot[T], i : Int32) -> T {
  if i == 0 && self.first is Some(item) {
    item
  } else {
    self.items[i]
  }
}

///|
/// An ordinary integer can look like an index. Always check array identity.
fn[T] marker_index(
  slots : Array[Slot[T]],
  items : Array[T],
  tag : (T) -> Value,
) -> Int32 {
  if !items.is_empty() &&
    tag(items[0]) is Int(i) &&
    slots.get(i) is Some(slot) &&
    physical_equal(items, slot.items) {
    i
  } else {
    -1
  }
}

///|
fn[T] Writer::enter(
  self : Writer,
  node : Value,
  depth : Int32,
  slots : Array[Slot[T]],
  items : Array[T],
  tag : (T) -> Value,
  mark : (Value) -> T,
) -> Slot[T]? raise WireError {
  let previous = marker_index(slots, items, tag)
  let mut cursor = previous
  while cursor >= 0 {
    let slot = slots[cursor]
    if physical_equal(node, slot.node) {
      self.byte(0x51)
      self.integer(slot.id)
      return None
    }
    cursor = slot.previous
  }
  // A cleared array may still have views into the unused buffer.
  let cleared = items.is_empty() && items.capacity() > 0
  if cleared {
    for pair in self.cleared {
      if physical_equal(node, pair.0) {
        self.byte(0x51)
        self.integer(pair.1)
        return None
      }
    }
  }
  if depth > self.max_depth {
    raise Invalid(self.out.length(), "nesting too deep")
  }
  let first = match slots.get(previous) {
    Some(slot) => slot.first
    None => items.get(0)
  }
  let slot = Slot::{ node, id: self.next_ref, items, first, previous, }
  self.next_ref += 1
  if cleared {
    self.cleared.push((node, slot.id))
  } else {
    let index = mark(Int(slots.length()))
    if items.is_empty() {
      items.push(index)
    } else {
      items[0] = index
    }
    slots.push(slot)
  }
  Some(slot)
}

///|
fn[T] restore(slots : Array[Slot[T]]) -> Unit {
  for slot in slots {
    if slot.previous < 0 {
      match slot.first {
        Some(x) => slot.items[0] = x
        None => {
          slot.items.clear()
          slot.items.shrink_to_fit()
        }
      }
    }
  }
}

///|
fn Writer::restore(self : Writer) -> Unit {
  restore(self.lists)
  restore(self.maps)
  restore(self.objects)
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
  fields : Slot[(String, Value)],
) -> Int32 raise WireError {
  let keys = [ for j in 0..<fields.length() => fields.at(j).0 ]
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

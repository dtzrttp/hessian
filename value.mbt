///|
/// A fixed list and a variable list have distinct wire forms. Reuse the
/// same composite value to share it. Arrays can be filled after construction.
pub(all) enum Value {
  Null
  Bool(Bool)
  Int(Int32)
  Long(Int64)
  Double(Double)
  Date(Int64)
  String(String)
  Binary(Bytes)
  List(String?, Array[Value])
  Variable(String?, Array[Value])
  Map(String?, Array[(Value, Value)])
  Object(String, Array[(String, Value)])
}

///|
/// Byte offset in the input or output and the reason processing stopped.
#derive(Debug)
pub(all) suberror WireError {
  Invalid(Int32, String)
}

///|
/// The draft assigns 0x5f to float32. Java peers use signed thousandths
/// and encode supplementary characters as two three-byte UTF-16 units.
#derive(Eq)
pub(all) enum Format {
  Standard
  Java
}

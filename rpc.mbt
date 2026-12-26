///|
/// A fault carries its original map so detail objects, extra fields
/// and references keep their identities.
pub(all) enum Message {
  Call(String, Array[Value])
  Reply(Value)
  Fault(Value)
}

///|
/// Mangling uses the declared signature, never runtime argument types.
pub fn overload(name : String, types : ArrayView[String]) -> String {
  if types.is_empty() {
    name
  } else {
    name + "_" + types.join("_")
  }
}

///|
pub fn overload_arity(name : String, count : Int32) -> String raise WireError {
  guard count >= 0 else { raise Invalid(0, "negative arity") }
  name + "_" + count.to_string()
}

///|
/// Standard messages require one of the five Hessian 2.0 fault codes.
/// Java messages also allow nonempty application codes. Checked at encoding.
pub fn fault(code : String, message : String, detail? : Value) -> Message {
  let fields : Array[(Value, Value)] = [
    (String("code"), String(code)),
    (String("message"), String(message)),
  ]
  if detail is Some(d) {
    fields.push((String("detail"), d))
  }
  Fault(Map(None, fields))
}

///|
fn validate_fault(
  value : Value,
  format : Format,
  pos : Int32,
) -> Unit raise WireError {
  guard value is Map(_, entries) else {
    raise Invalid(pos, "expected fault map")
  }
  let mut code = false
  let mut message = false
  let mut detail = false
  for entry in entries {
    match entry {
      (String("code"), String(s)) if !code && !s.is_empty() => {
        // The standard enumerates five codes. Java servers may add their own.
        if format == Standard {
          guard s
            is ("ProtocolException"
            | "NoSuchObjectException"
            | "NoSuchMethodException"
            | "RequireHeaderException"
            | "ServiceException") else {
            raise Invalid(pos, "unknown fault code")
          }
        }
        code = true
      }
      (String("message"), String(_)) if !message => message = true
      (String("message"), Null) if !message && format == Java => message = true
      (String("detail"), _) if !detail => detail = true
      (String("code" | "message" | "detail"), _) =>
        raise Invalid(pos, "invalid fault field")
      (String(_), _) => ()
      _ => raise Invalid(pos, "expected fault field name")
    }
  }
  if !code || !message {
    raise Invalid(pos, "missing fault code or message")
  }
}

///|
fn message_writer(format : Format, max_depth : Int32) -> Writer raise WireError {
  let w = writer(format, true, max_depth)
  w.out.write_bytesview(b"H\x02\x00")
  w
}

///|
fn validate_method(
  name : String,
  allow_reserved : Bool,
) -> Unit raise WireError {
  guard !name.is_empty() else { raise Invalid(4, "empty method") }
  if !allow_reserved && name.has_prefix("_hessian_") {
    raise Invalid(4, "reserved method name")
  }
}

///|
/// Encode a complete RPC message. Only protocol handlers should opt in
/// to the reserved _hessian_ method namespace.
pub fn encode_message(
  message : Message,
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
  allow_reserved~ : Bool = false,
) -> Bytes raise WireError {
  let w = message_writer(format, max_depth)
  defer w.restore()
  match message {
    Call(name, args) => {
      validate_method(name, allow_reserved)
      w.byte(0x43)
      w.string(name)
      w.integer(args.length())
      for arg in args {
        w.value(arg, 0)
      }
    }
    Reply(v) => {
      w.byte(0x52)
      w.value(v, 0)
    }
    Fault(v) => {
      validate_fault(v, format, 4)
      w.byte(0x46)
      w.value(v, 0)
    }
  }
  w.out.to_bytes()
}

///|
fn Reader::version(self : Reader) -> Unit raise WireError {
  guard self.byte() == 0x48 && self.byte() == 2 && self.byte() == 0 else {
    raise Invalid(0, "expected Hessian 2.0")
  }
}

///|
/// Accept F map and bare fault pairs. Reserved _hessian_ calls are opt-in.
pub fn decode_message(
  data : Bytes,
  format~ : Format = Standard,
  max_depth~ : Int32 = 256,
  allow_reserved~ : Bool = false,
) -> Message raise WireError {
  read_frame(data, format, max_depth, r => {
    r.version()
    match r.byte() {
      0x43 => {
        let name = r.string()
        validate_method(name, allow_reserved)
        let n = r.count()
        Call(name, [ for _ in 0..<n => r.value(0) ])
      }
      0x52 => Reply(r.value(0))
      0x46 => {
        let value = if r.peek() is (0x48 | 0x4d) {
          r.value(0)
        } else {
          let fields = []
          while r.peek() != 0x5a {
            let key = r.string()
            fields.push((Value::String(key), r.value(0)))
          }
          r.pos += 1
          Value::Map(None, fields)
        }
        validate_fault(value, format, 4)
        Fault(value)
      }
      _ => raise Invalid(3, "expected call, reply or fault")
    }
  })
}

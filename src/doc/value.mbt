///|
/// Errors raised when decoding a binary document delta or snapshot fails.
#derive(Eq, Debug)
pub suberror DocDecodeError {
  MalformedDelta(String)
  LimitExceeded(String)
}

///|
fn write_str(buf : Buffer, s : String) -> Unit {
  let bytes = @utf8.encode(s)
  @leb128.write(buf, bytes.length().to_uint64())
  buf.write_bytesview(bytes[:])
}

///|
fn read_str(bs : BytesView, at : Int32) -> (String, Int32) raise DocDecodeError {
  let (len_u, used) = @leb128.decode(bs, at~) catch {
    _ => raise MalformedDelta("bad leb128 string length")
  }
  let next = at + used
  let len = len_u.to_int()
  if len < 0 || next + len > bs.length() {
    raise MalformedDelta("string out of bounds")
  }
  let s = @utf8.decode(bs[next:next + len]) catch {
    _ => raise MalformedDelta("invalid utf8")
  }
  (s, next + len)
}

///|
fn zigzag_encode(n : Int64) -> UInt64 {
  ((n << 1) ^ (n >> 63)).reinterpret_as_uint64()
}

///|
fn zigzag_decode(u : UInt64) -> Int64 {
  (u >> 1).reinterpret_as_int64() ^ -(u & 1UL).reinterpret_as_int64()
}

///|
fn intern_doc_str(
  table : Array[String],
  index : Map[String, Int32],
  s : String,
) -> Int32 {
  match index.get(s) {
    Some(i) => i
    None => {
      let i = table.length()
      table.push(s)
      index[s] = i
      i
    }
  }
}

///|
fn write_value(buf : Buffer, value : DocValue?, use_zigzag : Bool) -> Unit {
  match value {
    None => buf.write_byte(b'\x00')
    Some(DocValue::Null) => buf.write_byte(b'\x01')
    Some(DocValue::Bool(b)) => {
      buf.write_byte(b'\x02')
      buf.write_byte(if b { b'\x01' } else { b'\x00' })
    }
    Some(DocValue::Int(n)) => {
      buf.write_byte(b'\x03')
      @leb128.write(
        buf,
        if use_zigzag {
          zigzag_encode(n)
        } else {
          n.reinterpret_as_uint64()
        },
      )
    }
    Some(DocValue::Str(s)) => {
      buf.write_byte(b'\x04')
      write_str(buf, s)
    }
    Some(DocValue::Float(f)) => {
      buf.write_byte(b'\x05')
      @leb128.write(buf, f.reinterpret_as_uint64())
    }
    Some(DocValue::Bytes(bs)) => {
      buf.write_byte(b'\x06')
      @leb128.write(buf, bs.length().to_uint64())
      buf.write_bytesview(bs[:])
    }
    Some(DocValue::List(items)) => {
      buf.write_byte(b'\x07')
      @leb128.write(buf, items.length().to_uint64())
      for it in items {
        write_value(buf, Some(it), use_zigzag)
      }
    }
    Some(DocValue::Map(pairs)) => {
      buf.write_byte(b'\x08')
      @leb128.write(buf, pairs.length().to_uint64())
      for pair in pairs {
        write_str(buf, pair.0)
        write_value(buf, Some(pair.1), use_zigzag)
      }
    }
    Some(DocValue::Counter(n)) => {
      buf.write_byte(b'\x09')
      @leb128.write(buf, zigzag_encode(n))
    }
    Some(DocValue::Text(s)) => {
      buf.write_byte(b'\x0a')
      write_str(buf, s)
    }
  }
}

///|
fn read_value(
  bs : BytesView,
  at : Int32,
  use_zigzag : Bool,
  depth : Int32,
  lim : @spec.DecodeLimits,
) -> (DocValue?, Int32) raise DocDecodeError {
  lim.check_depth(depth) catch {
    @spec.CrdtError::Exceeded(m) => raise LimitExceeded(m)
    @spec.CrdtError::Refused(m) => raise MalformedDelta(m)
  }
  if at >= bs.length() {
    raise MalformedDelta("missing value tag")
  }
  let tag = bs[at]
  let pos = at + 1
  match tag {
    b'\x00' => (None, pos)
    b'\x01' => (Some(DocValue::Null), pos)
    b'\x02' => {
      if pos >= bs.length() {
        raise MalformedDelta("missing bool")
      }
      (Some(DocValue::Bool(bs[pos] != b'\x00')), pos + 1)
    }
    b'\x03' => {
      let (raw, u) = @leb128.decode(bs, at=pos) catch {
        _ => raise MalformedDelta("bad int")
      }
      let v = if use_zigzag {
        zigzag_decode(raw)
      } else {
        raw.reinterpret_as_int64()
      }
      (Some(DocValue::Int(v)), pos + u)
    }
    b'\x04' => {
      let (s, p) = read_str(bs, pos)
      (Some(DocValue::Str(s)), p)
    }
    b'\x05' => {
      let (raw, u) = @leb128.decode(bs, at=pos) catch {
        _ => raise MalformedDelta("bad float")
      }
      (Some(DocValue::Float(raw.reinterpret_as_double())), pos + u)
    }
    b'\x06' => {
      let (len_u, u) = @leb128.decode(bs, at=pos) catch {
        _ => raise MalformedDelta("bad bytes length")
      }
      let next = pos + u
      let len = len_u.to_int()
      if len < 0 || next + len > bs.length() {
        raise MalformedDelta("bytes out of bounds")
      }
      let out = Buffer()
      out.write_bytesview(bs[next:next + len])
      (Some(DocValue::Bytes(out.to_bytes())), next + len)
    }
    b'\x07' => {
      let (len_u, u) = @leb128.decode(bs, at=pos) catch {
        _ => raise MalformedDelta("bad list length")
      }
      let mut p = pos + u
      let n = len_u.to_int()
      if n < 0 || n > lim.max_ops {
        raise LimitExceeded("list length exceeds max_ops")
      }
      let items : Array[DocValue] = []
      for _i = 0; _i < n; _i = _i + 1 {
        let (v, np) = read_value(bs, p, use_zigzag, depth + 1, lim)
        match v {
          Some(x) => items.push(x)
          None => items.push(DocValue::Null)
        }
        p = np
      }
      (Some(DocValue::List(items)), p)
    }
    b'\x08' => {
      let (len_u, u) = @leb128.decode(bs, at=pos) catch {
        _ => raise MalformedDelta("bad map length")
      }
      let mut p = pos + u
      let n = len_u.to_int()
      if n < 0 || n > lim.max_ops {
        raise LimitExceeded("map length exceeds max_ops")
      }
      let pairs : Array[(String, DocValue)] = []
      for _i = 0; _i < n; _i = _i + 1 {
        let (k, kp) = read_str(bs, p)
        let (v, vp) = read_value(bs, kp, use_zigzag, depth + 1, lim)
        match v {
          Some(x) => pairs.push((k, x))
          None => pairs.push((k, DocValue::Null))
        }
        p = vp
      }
      (Some(DocValue::Map(pairs)), p)
    }
    b'\x09' => {
      let (raw, u) = @leb128.decode(bs, at=pos) catch {
        _ => raise MalformedDelta("bad counter")
      }
      (Some(DocValue::Counter(zigzag_decode(raw))), pos + u)
    }
    b'\x0a' => {
      let (s, p) = read_str(bs, pos)
      (Some(DocValue::Text(s)), p)
    }
    _ => raise MalformedDelta("unknown value tag")
  }
}

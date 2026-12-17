///|
/// JSON-compatible scalar stored in a document field.
#derive(Eq, Debug)
pub(all) enum DocValue {
  Null
  Bool(Bool)
  Int(Int64)
  Str(String)
}

///|
/// One document operation with field key, optional value, clock and sequence.
#derive(Eq, Debug)
pub struct DocOp {
  key : String
  value : DocValue?
  hlc : @spec.Hlc
  seq : UInt64
}

///|
/// Errors raised when decoding a binary delta fails.
#derive(Eq, Debug)
pub suberror DocDecodeError {
  MalformedDelta(String)
}

///|
/// JSON-style document CRDT with LEB128 delta encoding.
#derive(Eq, Debug)
pub struct DocCrdt {
  replica : @spec.ReplicaId
  mut hlc : @spec.Hlc
  vv : @spec.VersionVector
  fields : Map[String, (DocValue?, @spec.Hlc)]
  ops : Array[DocOp]
}

///|
/// Create an empty document replica.
pub fn DocCrdt::new(replica : @spec.ReplicaId) -> DocCrdt {
  {
    replica,
    hlc: @spec.Hlc::new(replica),
    vv: @spec.VersionVector::new(),
    fields: Map([]),
    ops: [],
  }
}

///|
/// Write a field value observed at `now_ms`.
pub fn DocCrdt::put(
  self : DocCrdt,
  key : String,
  value : DocValue,
  now_ms~ : UInt64 = 1UL,
) -> Unit {
  self.hlc = self.hlc.tick(now_ms)
  let seq = self.vv.increment(self.replica)
  let op : DocOp = { key, value: Some(value), hlc: self.hlc, seq, }
  self.apply_op(op)
}

///|
/// Delete a field observed at `now_ms`.
pub fn DocCrdt::delete(
  self : DocCrdt,
  key : String,
  now_ms~ : UInt64 = 1UL,
) -> Unit {
  self.hlc = self.hlc.tick(now_ms)
  let seq = self.vv.increment(self.replica)
  let op : DocOp = { key, value: None, hlc: self.hlc, seq, }
  self.apply_op(op)
}

///|
/// Read the visible value of a field, if present.
pub fn DocCrdt::get(self : DocCrdt, key : String) -> DocValue? {
  match self.fields.get(key) {
    Some((v, _)) => v
    None => None
  }
}

///|
fn DocCrdt::apply_op(self : DocCrdt, op : DocOp) -> Unit {
  if !self.ops.contains(op) {
    self.ops.push(op)
  }
  self.vv.set(op.hlc.replica, op.seq)
  self.hlc = self.hlc.receive(op.hlc, op.hlc.wall_ms)
  match self.fields.get(op.key) {
    Some((_, cur_hlc)) =>
      if op.hlc > cur_hlc {
        self.fields[op.key] = (op.value, op.hlc)
      }
    None => self.fields[op.key] = (op.value, op.hlc)
  }
}

///|
/// Return operations not yet covered by `remote_vv`.
pub fn DocCrdt::delta_since(
  self : DocCrdt,
  remote_vv : @spec.VersionVector,
) -> Array[DocOp] {
  let out : Array[DocOp] = []
  for op in self.ops {
    if op.seq > remote_vv.get(op.hlc.replica) {
      out.push(op)
    }
  }
  out
}

///|
/// Apply decoded operations locally.
pub fn DocCrdt::apply_delta(self : DocCrdt, ops : Array[DocOp]) -> Unit {
  for op in ops {
    self.apply_op(op)
  }
}

///|
/// Apply all operations from another document.
pub fn DocCrdt::merge(self : DocCrdt, other : DocCrdt) -> Unit {
  self.apply_delta(other.ops)
}

///|
/// Return the version vector of applied operations.
pub fn DocCrdt::state_vector(self : DocCrdt) -> @spec.VersionVector {
  self.vv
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
/// Encode operations into the compact LEB128 wire format.
pub fn encode_delta(ops : Array[DocOp]) -> Bytes {
  let buf = Buffer()
  @leb128.write(buf, ops.length().to_uint64())
  for op in ops {
    write_str(buf, op.key)
    write_str(buf, op.hlc.replica.as_str())
    @leb128.write(buf, op.hlc.wall_ms)
    @leb128.write(buf, op.hlc.logical.to_uint64())
    @leb128.write(buf, op.seq)
    match op.value {
      None => buf.write_byte(b'\x00')
      Some(DocValue::Null) => buf.write_byte(b'\x01')
      Some(DocValue::Bool(b)) => {
        buf.write_byte(b'\x02')
        buf.write_byte(if b { b'\x01' } else { b'\x00' })
      }
      Some(DocValue::Int(n)) => {
        buf.write_byte(b'\x03')
        @leb128.write(buf, n.reinterpret_as_uint64())
      }
      Some(DocValue::Str(s)) => {
        buf.write_byte(b'\x04')
        write_str(buf, s)
      }
    }
  }
  buf.to_bytes()
}

///|
/// Decode a LEB128 wire delta into operations.
pub fn decode_delta(bs : BytesView) -> Array[DocOp] raise DocDecodeError {
  let (count_u, used0) = @leb128.decode(bs, at=0) catch {
    _ => raise MalformedDelta("bad op count")
  }
  let mut pos = used0
  let count = count_u.to_int()
  let out : Array[DocOp] = []
  for _i = 0; _i < count; _i = _i + 1 {
    let (key, p1) = read_str(bs, pos)
    let (rep_str, p2) = read_str(bs, p1)
    let (wall_ms, u3) = @leb128.decode(bs, at=p2) catch {
      _ => raise MalformedDelta("bad wall_ms")
    }
    let p3 = p2 + u3
    let (logical_u, u4) = @leb128.decode(bs, at=p3) catch {
      _ => raise MalformedDelta("bad logical")
    }
    let p4 = p3 + u4
    let (seq, u5) = @leb128.decode(bs, at=p4) catch {
      _ => raise MalformedDelta("bad seq")
    }
    let p5 = p4 + u5
    if p5 >= bs.length() {
      raise MalformedDelta("missing value tag")
    }
    let tag = bs[p5]
    pos = p5 + 1
    let value : DocValue? = match tag {
      b'\x00' => None
      b'\x01' => Some(DocValue::Null)
      b'\x02' => {
        if pos >= bs.length() {
          raise MalformedDelta("missing bool")
        }
        let b = bs[pos] != b'\x00'
        pos = pos + 1
        Some(DocValue::Bool(b))
      }
      b'\x03' => {
        let (raw, u6) = @leb128.decode(bs, at=pos) catch {
          _ => raise MalformedDelta("bad int")
        }
        pos = pos + u6
        Some(DocValue::Int(raw.reinterpret_as_int64()))
      }
      b'\x04' => {
        let (s, p6) = read_str(bs, pos)
        pos = p6
        Some(DocValue::Str(s))
      }
      _ => raise MalformedDelta("unknown value tag")
    }
    let hlc = @spec.Hlc::new(
      @spec.ReplicaId::new(rep_str),
      wall_ms~,
      logical=logical_u.to_uint(),
    )
    out.push({ key, value, hlc, seq, })
  }
  out
}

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
/// Change notification emitted when a document field transitions to a new visible value.
#derive(Eq, Debug)
pub struct DocEvent {
  key : String
  old_value : DocValue?
  new_value : DocValue?
  hlc : @spec.Hlc
}

///|
/// Return the current number of retained operations in the document log.
pub fn DocCrdt::op_count(self : DocCrdt) -> Int32 {
  self.ops.length()
}

///|
/// Return all live (non-deleted) document keys in sorted order.
pub fn DocCrdt::keys(self : DocCrdt) -> Array[String] {
  let out : Array[String] = []
  for k, pair in self.fields {
    if pair.0 is Some(_) {
      out.push(k)
    }
  }
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
/// Apply operations and return sorted change events for keys whose visible value changed.
pub fn DocCrdt::apply_delta_events(
  self : DocCrdt,
  ops : Array[DocOp],
) -> Array[DocEvent] {
  let before : Map[String, DocValue?] = Map([])
  let touched : Map[String, Bool] = Map([])
  for op in ops {
    if !touched.get(op.key).unwrap_or(false) {
      before[op.key] = self.get(op.key)
      touched[op.key] = true
    }
  }
  self.apply_delta(ops)
  let events : Array[DocEvent] = []
  for k, _ in touched {
    let old_val = before.get(k).unwrap_or(None)
    match self.fields.get(k) {
      Some((new_val, hlc)) =>
        if new_val != old_val {
          events.push({ key: k, old_value: old_val, new_value: new_val, hlc, })
        }
      None => ()
    }
  }
  events.sort_by(fn(a, b) { a.key.compare(b.key) })
  events
}

///|
/// Compact superseded operations and drop tombstones covered by `stable_vv`.
pub fn DocCrdt::compact(
  self : DocCrdt,
  stable_vv : @spec.VersionVector,
) -> Int32 {
  let winners : Map[String, DocOp] = Map([])
  for op in self.ops {
    match winners.get(op.key) {
      Some(cur) => if op.hlc > cur.hlc { winners[op.key] = op }
      None => winners[op.key] = op
    }
  }
  let before_len = self.ops.length()
  let kept : Array[DocOp] = []
  let drop_keys : Array[String] = []
  for k, op in winners {
    let is_stable_tombstone = op.value is None &&
      op.seq <= stable_vv.get(op.hlc.replica)
    if is_stable_tombstone {
      drop_keys.push(k)
    } else {
      kept.push(op)
    }
  }
  kept.sort_by(fn(a, b) { Compare::compare(a.hlc, b.hlc) })
  self.ops.clear()
  for op in kept {
    self.ops.push(op)
  }
  for k in drop_keys {
    self.fields.remove(k)
  }
  before_len - self.ops.length()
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
/// Encode operations with interned string tables and delta-coded clocks (`MDC1`).
pub fn encode_compact(ops : Array[DocOp]) -> Bytes {
  let keys : Array[String] = []
  let key_idx : Map[String, Int32] = Map([])
  let reps : Array[String] = []
  let rep_idx : Map[String, Int32] = Map([])
  for op in ops {
    ignore(intern_doc_str(keys, key_idx, op.key))
    ignore(intern_doc_str(reps, rep_idx, op.hlc.replica.as_str()))
  }
  let buf = Buffer()
  buf.write_bytesview(b"MDC1"[:])
  @leb128.write(buf, keys.length().to_uint64())
  for k in keys {
    write_str(buf, k)
  }
  @leb128.write(buf, reps.length().to_uint64())
  for r in reps {
    write_str(buf, r)
  }
  @leb128.write(buf, ops.length().to_uint64())
  let mut prev_wall = 0UL
  let mut prev_seq = 0UL
  for op in ops {
    @leb128.write(buf, key_idx.get(op.key).unwrap_or(0).to_uint64())
    @leb128.write(
      buf,
      rep_idx.get(op.hlc.replica.as_str()).unwrap_or(0).to_uint64(),
    )
    let dw = (op.hlc.wall_ms - prev_wall).reinterpret_as_int64()
    @leb128.write(buf, zigzag_encode(dw))
    prev_wall = op.hlc.wall_ms
    @leb128.write(buf, op.hlc.logical.to_uint64())
    let ds = (op.seq - prev_seq).reinterpret_as_int64()
    @leb128.write(buf, zigzag_encode(ds))
    prev_seq = op.seq
    match op.value {
      None => buf.write_byte(b'\x00')
      Some(DocValue::Null) => buf.write_byte(b'\x01')
      Some(DocValue::Bool(b)) => {
        buf.write_byte(b'\x02')
        buf.write_byte(if b { b'\x01' } else { b'\x00' })
      }
      Some(DocValue::Int(n)) => {
        buf.write_byte(b'\x03')
        @leb128.write(buf, zigzag_encode(n))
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
/// Decode a compact delta stream (`MDC1`) back into operations.
pub fn decode_compact(bs : BytesView) -> Array[DocOp] raise DocDecodeError {
  if bs.length() < 4 ||
    bs[0] != b'M' ||
    bs[1] != b'D' ||
    bs[2] != b'C' ||
    bs[3] != b'1' {
    raise MalformedDelta("bad compact magic header")
  }
  let (key_count_u, uk) = @leb128.decode(bs, at=4) catch {
    _ => raise MalformedDelta("bad key table count")
  }
  let mut pos = 4 + uk
  let keys : Array[String] = []
  let key_count = key_count_u.to_int()
  for _i = 0; _i < key_count; _i = _i + 1 {
    let (s, next_p) = read_str(bs, pos)
    keys.push(s)
    pos = next_p
  }
  let (rep_count_u, ur) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad replica table count")
  }
  pos = pos + ur
  let reps : Array[String] = []
  let rep_count = rep_count_u.to_int()
  for _i = 0; _i < rep_count; _i = _i + 1 {
    let (s, next_p) = read_str(bs, pos)
    reps.push(s)
    pos = next_p
  }
  let (op_count_u, uo) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad compact op count")
  }
  pos = pos + uo
  let op_count = op_count_u.to_int()
  let out : Array[DocOp] = []
  let mut prev_wall = 0UL
  let mut prev_seq = 0UL
  for _i = 0; _i < op_count; _i = _i + 1 {
    let (ki_u, u1) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad key index")
    }
    pos = pos + u1
    let (ri_u, u2) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad replica index")
    }
    pos = pos + u2
    let ki = ki_u.to_int()
    let ri = ri_u.to_int()
    if ki < 0 || ki >= keys.length() || ri < 0 || ri >= reps.length() {
      raise MalformedDelta("table index out of range")
    }
    let (dw_u, u3) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad wall_ms delta")
    }
    pos = pos + u3
    let wall_ms = prev_wall + zigzag_decode(dw_u).reinterpret_as_uint64()
    prev_wall = wall_ms
    let (logical_u, u4) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad logical")
    }
    pos = pos + u4
    let (ds_u, u5) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad seq delta")
    }
    pos = pos + u5
    let seq = prev_seq + zigzag_decode(ds_u).reinterpret_as_uint64()
    prev_seq = seq
    if pos >= bs.length() {
      raise MalformedDelta("missing value tag")
    }
    let tag = bs[pos]
    pos = pos + 1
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
          _ => raise MalformedDelta("bad compact int")
        }
        pos = pos + u6
        Some(DocValue::Int(zigzag_decode(raw)))
      }
      b'\x04' => {
        let (s, p6) = read_str(bs, pos)
        pos = p6
        Some(DocValue::Str(s))
      }
      _ => raise MalformedDelta("unknown value tag")
    }
    let hlc = @spec.Hlc::new(
      @spec.ReplicaId::new(reps[ri]),
      wall_ms~,
      logical=logical_u.to_uint(),
    )
    out.push({ key: keys[ki], value, hlc, seq, })
  }
  out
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

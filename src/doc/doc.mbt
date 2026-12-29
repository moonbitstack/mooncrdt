///|
/// JSON-compatible scalar or nested container stored in a document field.
#derive(Eq, Debug)
pub(all) enum DocValue {
  Null
  Bool(Bool)
  Int(Int64)
  Float(Double)
  Str(String)
  Bytes(Bytes)
  List(Array[DocValue])
  Map(Array[(String, DocValue)])
  Counter(Int64)
  Text(String)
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
/// JSON-style recursive document CRDT with HLC ordering, JSON projection,
/// delta sync, and columnar snapshot support.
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
/// Convert a `DocValue` into a standard `@json.Json` value.
pub fn DocValue::to_json(self : DocValue) -> @json.Json {
  match self {
    DocValue::Null => @json.Json::null()
    DocValue::Bool(b) => @json.Json::boolean(b)
    DocValue::Int(n) => @json.Json::number(n.to_double())
    DocValue::Float(f) => @json.Json::number(f)
    DocValue::Str(s) | DocValue::Text(s) => @json.Json::string(s)
    DocValue::Counter(c) => @json.Json::number(c.to_double())
    DocValue::Bytes(bs) => {
      let arr : Array[@json.Json] = []
      for i = 0; i < bs.length(); i = i + 1 {
        arr.push(@json.Json::number(bs[i].to_int().to_double()))
      }
      @json.Json::array(arr)
    }
    DocValue::List(items) => {
      let arr : Array[@json.Json] = []
      for it in items {
        arr.push(it.to_json())
      }
      @json.Json::array(arr)
    }
    DocValue::Map(pairs) => {
      let obj : Map[String, @json.Json] = Map([])
      for pair in pairs {
        obj[pair.0] = pair.1.to_json()
      }
      @json.Json::object(obj)
    }
  }
}

///|
/// Convert a standard `@json.Json` value into a `DocValue`.
pub fn DocValue::from_json(json : @json.Json) -> DocValue {
  match json {
    Null => DocValue::Null
    True => DocValue::Bool(true)
    False => DocValue::Bool(false)
    Number(n, ..) => {
      let i = n.to_int64()
      if i.to_double() == n {
        DocValue::Int(i)
      } else {
        DocValue::Float(n)
      }
    }
    String(s) => DocValue::Str(s)
    Array(items) => {
      let out : Array[DocValue] = []
      for it in items {
        out.push(DocValue::from_json(it))
      }
      DocValue::List(out)
    }
    Object(obj) => {
      let pairs : Array[(String, DocValue)] = []
      for k, v in obj {
        pairs.push((k, DocValue::from_json(v)))
      }
      pairs.sort_by(fn(a, b) { a.0.compare(b.0) })
      DocValue::Map(pairs)
    }
  }
}

///|
/// Project all live document fields into a `@json.Json` object.
pub fn DocCrdt::to_json(self : DocCrdt) -> @json.Json {
  let obj : Map[String, @json.Json] = Map([])
  for k in self.keys() {
    match self.get(k) {
      Some(v) => obj[k] = v.to_json()
      None => ()
    }
  }
  @json.Json::object(obj)
}

///|
/// Import all top-level keys from a `@json.Json` object into this document.
pub fn DocCrdt::from_json(
  self : DocCrdt,
  json : @json.Json,
  now_ms~ : UInt64 = 1UL,
) -> Unit {
  match json {
    Object(obj) => {
      let keys : Array[String] = []
      for k, _ in obj {
        keys.push(k)
      }
      keys.sort_by(fn(a, b) { a.compare(b) })
      for k in keys {
        match obj.get(k) {
          Some(v) => self.put(k, DocValue::from_json(v), now_ms~)
          None => ()
        }
      }
    }
    _ => ()
  }
}

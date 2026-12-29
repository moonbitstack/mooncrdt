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
/// Structured patch pairing raw delta operations with derived field transition events.
#derive(Eq, Debug)
pub struct DocPatch {
  ops : Array[DocOp]
  events : Array[DocEvent]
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
/// Reconstruct the historical document snapshot containing only operations covered by `vv`.
pub fn DocCrdt::checkout(self : DocCrdt, vv : @spec.VersionVector) -> DocCrdt {
  let snap = DocCrdt::new(self.replica)
  for op in self.ops {
    if op.seq <= vv.get(op.hlc.replica) {
      snap.apply_op(op)
    }
  }
  snap
}

///|
/// Compute a structured `DocPatch` containing all changes since `from_vv`.
pub fn DocCrdt::diff_patch(
  self : DocCrdt,
  from_vv : @spec.VersionVector,
) -> DocPatch {
  let base = self.checkout(from_vv)
  let ops = self.delta_since(from_vv)
  let events = base.apply_delta_events(ops)
  { ops, events, }
}

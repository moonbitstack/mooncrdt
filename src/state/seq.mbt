///|
/// Unique identifier of an element in a generic Replicated Growable Array.
#derive(Eq, Compare, Hash, Debug)
pub struct RgaId {
  replica : @spec.ReplicaId
  seq : UInt64
}

///|
/// One element node in a generic `Rga[T]` sequence.
#derive(Eq, Debug)
pub struct RgaItem[T] {
  id : RgaId
  origin : RgaId?
  value : T
  mut deleted : Bool
}

///|
/// Generic Replicated Growable Array supporting arbitrary element types `T`.
#derive(Eq, Debug)
pub struct Rga[T] {
  replica : @spec.ReplicaId
  vv : @spec.VersionVector
  items : Array[RgaItem[T]]
}

///|
/// Create an empty generic RGA sequence for `replica`.
pub fn[T] Rga::new(replica : @spec.ReplicaId) -> Rga[T] {
  { replica, vv: @spec.VersionVector::new(), items: [], }
}

///|
fn[T] Rga::visible_indices(self : Rga[T]) -> Array[Int32] {
  let out : Array[Int32] = []
  for i = 0; i < self.items.length(); i = i + 1 {
    if !self.items[i].deleted {
      out.push(i)
    }
  }
  out
}

///|
fn[T] Rga::find_index(self : Rga[T], id : RgaId) -> Int32? {
  for i = 0; i < self.items.length(); i = i + 1 {
    if self.items[i].id == id {
      return Some(i)
    }
  }
  None
}

///|
/// Integrate one RGA item deterministically according to origin and id order.
pub fn[T] Rga::integrate(self : Rga[T], item : RgaItem[T]) -> Unit {
  if self.find_index(item.id) is Some(existing) {
    if item.deleted {
      self.items[existing].deleted = true
    }
    return
  }
  self.vv.set(item.id.replica, item.id.seq)
  let start = match item.origin {
    Some(o) =>
      match self.find_index(o) {
        Some(idx) => idx + 1
        None => 0
      }
    None => 0
  }
  let mut pos = start
  while pos < self.items.length() {
    let cur = self.items[pos]
    // Standard RGA ordering: newer/larger (seq, replica) sorts earlier among siblings.
    if cur.id.seq > item.id.seq ||
      (cur.id.seq == item.id.seq && cur.id.replica > item.id.replica) {
      pos = pos + 1
    } else {
      break
    }
  }
  let next : Array[RgaItem[T]] = []
  for i = 0; i < pos; i = i + 1 {
    next.push(self.items[i])
  }
  next.push(item)
  for i = pos; i < self.items.length(); i = i + 1 {
    next.push(self.items[i])
  }
  self.items.clear()
  for it in next {
    self.items.push(it)
  }
}

///|
/// Insert `value` at visible `index` (clamped to `[0, len]`).
pub fn[T] Rga::insert_at(self : Rga[T], index : Int32, value : T) -> RgaId {
  let vis = self.visible_indices()
  let clamped = if index < 0 {
    0
  } else if index > vis.length() {
    vis.length()
  } else {
    index
  }
  let origin : RgaId? = if clamped == 0 {
    None
  } else {
    Some(self.items[vis[clamped - 1]].id)
  }
  let seq = self.vv.increment(self.replica)
  let id : RgaId = { replica: self.replica, seq, }
  self.integrate({ id, origin, value, deleted: false, })
  id
}

///|
/// Tombstone the visible element at `index`, returning true when deleted.
pub fn[T] Rga::delete_at(self : Rga[T], index : Int32) -> Bool {
  let vis = self.visible_indices()
  if index < 0 || index >= vis.length() {
    return false
  }
  self.items[vis[index]].deleted = true
  true
}

///|
/// Return the visible element at `index`, if in bounds.
#alias("_[_]")
pub fn[T] Rga::get(self : Rga[T], index : Int32) -> T? {
  let vis = self.visible_indices()
  if index < 0 || index >= vis.length() {
    return None
  }
  Some(self.items[vis[index]].value)
}

///|
/// Return the count of visible elements.
pub fn[T] Rga::len(self : Rga[T]) -> Int32 {
  self.visible_indices().length()
}

///|
/// Return all visible elements in sequence order.
pub fn[T] Rga::to_array(self : Rga[T]) -> Array[T] {
  let out : Array[T] = []
  for it in self.items {
    if !it.deleted {
      out.push(it.value)
    }
  }
  out
}

///|
/// Iterate over visible elements in sequence order.
pub fn[T] Rga::iter(self : Rga[T]) -> Iter[T] {
  self.to_array().iter()
}

///|
/// Return the version vector covering integrated items.
pub fn[T] Rga::state_vector(self : Rga[T]) -> @spec.VersionVector {
  self.vv
}

///|
fn[T] has_rga_id(items : Array[RgaItem[T]], id : RgaId) -> Bool {
  for it in items {
    if it.id == id {
      return true
    }
  }
  false
}

///|
/// Return items not yet covered by `remote_vv` (plus tombstones) in causal order.
pub fn[T] Rga::delta_since(
  self : Rga[T],
  remote_vv : @spec.VersionVector,
) -> Array[RgaItem[T]] {
  let selected : Array[RgaItem[T]] = []
  for it in self.items {
    if it.id.seq > remote_vv.get(it.id.replica) || it.deleted {
      selected.push(it)
    }
  }
  let out : Array[RgaItem[T]] = []
  let emitted : Array[RgaItem[T]] = []
  let mut progressed = true
  while out.length() < selected.length() && progressed {
    progressed = false
    for it in selected {
      if has_rga_id(emitted, it.id) {
        continue
      }
      let ready = match it.origin {
        Some(o) => !has_rga_id(selected, o) || has_rga_id(emitted, o)
        None => true
      }
      if ready {
        out.push(it)
        emitted.push(it)
        progressed = true
      }
    }
  }
  for it in selected {
    if !has_rga_id(emitted, it.id) {
      out.push(it)
    }
  }
  out
}

///|
/// Apply a delta of RGA items.
pub fn[T] Rga::apply_delta(self : Rga[T], delta : Array[RgaItem[T]]) -> Unit {
  for it in delta {
    self.integrate(it)
  }
}

///|
/// Merge all items from another RGA replica into a new joined sequence.
pub fn[T] Rga::merge(self : Rga[T], other : Rga[T]) -> Rga[T] {
  let out = Rga::new(self.replica)
  out.apply_delta(self.items)
  out.apply_delta(other.items)
  out
}

///|
pub impl[T] @spec.Crdt for Rga[T] with fn merge(self, other) {
  self.merge(other)
}

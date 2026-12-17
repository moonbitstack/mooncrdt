///|
/// Grow-only counter with one monotonic slot per replica.
#derive(Eq, Debug)
pub struct GCounter {
  slots : Map[String, UInt64]
}

///|
/// Create an empty grow-only counter.
pub fn GCounter::new() -> GCounter {
  { slots: Map([]), }
}

///|
/// Increase the local replica slot by `delta` (defaults to one).
pub fn GCounter::inc(
  self : GCounter,
  replica : @spec.ReplicaId,
  delta~ : UInt64 = 1UL,
) -> Unit {
  let key = replica.as_str()
  let prev = self.slots.get(key).unwrap_or(0UL)
  self.slots[key] = prev + delta
}

///|
/// Return the sum of all replica slots.
pub fn GCounter::value(self : GCounter) -> UInt64 {
  let mut total = 0UL
  for _, v in self.slots {
    total = total + v
  }
  total
}

///|
/// Join two counters slot by slot.
pub fn GCounter::merge(self : GCounter, other : GCounter) -> GCounter {
  let out : Map[String, UInt64] = Map([])
  for k, v in self.slots {
    out[k] = v
  }
  for k, v in other.slots {
    let prev = out.get(k).unwrap_or(0UL)
    if v > prev {
      out[k] = v
    }
  }
  { slots: out, }
}

///|
pub impl @spec.Crdt for GCounter with fn merge(self, other) {
  self.merge(other)
}

///|
/// Positive-negative counter built from two grow-only counters.
#derive(Eq, Debug)
pub struct PNCounter {
  pos : GCounter
  neg : GCounter
}

///|
/// Create an empty positive-negative counter.
pub fn PNCounter::new() -> PNCounter {
  { pos: GCounter::new(), neg: GCounter::new(), }
}

///|
/// Increment the positive side for a replica.
pub fn PNCounter::inc(
  self : PNCounter,
  replica : @spec.ReplicaId,
  delta~ : UInt64 = 1UL,
) -> Unit {
  self.pos.inc(replica, delta~)
}

///|
/// Increment the negative side for a replica.
pub fn PNCounter::dec(
  self : PNCounter,
  replica : @spec.ReplicaId,
  delta~ : UInt64 = 1UL,
) -> Unit {
  self.neg.inc(replica, delta~)
}

///|
/// Return the positive total minus the negative total.
pub fn PNCounter::value(self : PNCounter) -> Int64 {
  self.pos.value().reinterpret_as_int64() -
  self.neg.value().reinterpret_as_int64()
}

///|
/// Join both sides of two counters.
pub fn PNCounter::merge(self : PNCounter, other : PNCounter) -> PNCounter {
  { pos: self.pos.merge(other.pos), neg: self.neg.merge(other.neg), }
}

///|
pub impl @spec.Crdt for PNCounter with fn merge(self, other) {
  self.merge(other)
}

///|
/// Last-writer-wins register ordered by hybrid logical clock.
#derive(Eq, Debug)
pub struct LwwRegister[T] {
  value : T
  hlc : @spec.Hlc
}

///|
/// Create a register holding `value` at clock `hlc`.
pub fn[T] LwwRegister::new(value : T, hlc : @spec.Hlc) -> LwwRegister[T] {
  { value, hlc, }
}

///|
/// Replace the value only when `hlc` is strictly newer.
pub fn[T] LwwRegister::set(
  self : LwwRegister[T],
  value : T,
  hlc : @spec.Hlc,
) -> LwwRegister[T] {
  if hlc > self.hlc {
    { value, hlc, }
  } else {
    self
  }
}

///|
/// Return the currently visible value.
pub fn[T] LwwRegister::get(self : LwwRegister[T]) -> T {
  self.value
}

///|
/// Keep the value whose clock is newer.
pub fn[T] LwwRegister::merge(
  self : LwwRegister[T],
  other : LwwRegister[T],
) -> LwwRegister[T] {
  if other.hlc > self.hlc {
    other
  } else {
    self
  }
}

///|
pub impl[T] @spec.Crdt for LwwRegister[T] with fn merge(self, other) {
  self.merge(other)
}

///|
/// One concurrent value in a multi-value register.
#derive(Eq, Debug)
pub struct MvEntry[T] {
  value : T
  vv : @spec.VersionVector
}

///|
/// Multi-value register that preserves concurrent writes until overwritten.
#derive(Eq, Debug)
pub struct MvRegister[T] {
  entries : Array[MvEntry[T]]
}

///|
/// Create an empty multi-value register.
pub fn[T] MvRegister::new() -> MvRegister[T] {
  { entries: [], }
}

///|
/// Write a new value that supersedes everything currently observed.
pub fn[T] MvRegister::set(
  self : MvRegister[T],
  value : T,
  replica : @spec.ReplicaId,
) -> MvRegister[T] {
  let vv = @spec.VersionVector::new()
  for entry in self.entries {
    for k, v in entry.vv.entries {
      vv.set(@spec.ReplicaId::new(k), v)
    }
  }
  ignore(vv.increment(replica))
  { entries: [{ value, vv, }], }
}

///|
/// Return all concurrent values.
pub fn[T] MvRegister::values(self : MvRegister[T]) -> Array[T] {
  self.entries.map(fn(e) { e.value })
}

///|
fn compare_version_vectors(
  a : @spec.VersionVector,
  b : @spec.VersionVector,
) -> Int32 {
  let left = a.to_entries()
  let right = b.to_entries()
  let n = if left.length() < right.length() {
    left.length()
  } else {
    right.length()
  }
  for i = 0; i < n; i = i + 1 {
    let c = left[i].0.compare(right[i].0)
    if c != 0 {
      return c
    }
    if left[i].1 < right[i].1 {
      return -1
    }
    if left[i].1 > right[i].1 {
      return 1
    }
  }
  left.length().compare(right.length())
}

///|
/// Join concurrent values and drop entries dominated by newer writes.
pub fn[T : Eq] MvRegister::merge(
  self : MvRegister[T],
  other : MvRegister[T],
) -> MvRegister[T] {
  let combined : Array[MvEntry[T]] = []
  for e in self.entries {
    combined.push(e)
  }
  for e in other.entries {
    if !combined.contains(e) {
      combined.push(e)
    }
  }
  let kept : Array[MvEntry[T]] = []
  for i = 0; i < combined.length(); i = i + 1 {
    let cand = combined[i]
    let mut dominated = false
    for j = 0; j < combined.length(); j = j + 1 {
      if i != j &&
        combined[j].vv.dominates(cand.vv) &&
        combined[j].vv != cand.vv {
        dominated = true
        break
      }
    }
    if !dominated {
      kept.push(cand)
    }
  }
  // Merge must be commutative even when compared structurally: order surviving
  // concurrent entries by their version vectors instead of merge arrival order.
  kept.sort_by(fn(a, b) { compare_version_vectors(a.vv, b.vv) })
  { entries: kept, }
}

///|
/// Unique add tag pairing a replica id with a sequence number.
#derive(Eq, Compare, Hash, Debug)
pub struct OrTag {
  replica : String
  seq : UInt64
}

///|
/// Observed-remove set with per-add tags and tombstones.
#derive(Debug)
pub struct OrSet[T] {
  adds : Map[T, Array[OrTag]]
  tombstones : Map[OrTag, Bool]
  mut next_seq : UInt64
}

///|
/// Create an empty observed-remove set.
pub fn[T : Eq + Hash] OrSet::new() -> OrSet[T] {
  { adds: Map([]), tombstones: Map([]), next_seq: 0UL, }
}

///|
/// Add an element under a fresh tag for the replica.
pub fn[T : Eq + Hash] OrSet::add(
  self : OrSet[T],
  replica : @spec.ReplicaId,
  item : T,
) -> Unit {
  self.next_seq = self.next_seq + 1UL
  let tag : OrTag = { replica: replica.as_str(), seq: self.next_seq, }
  let list = self.adds.get(item).unwrap_or([])
  list.push(tag)
  self.adds[item] = list
}

///|
/// Tombstone every add tag currently observed for the element.
pub fn[T : Eq + Hash] OrSet::remove(self : OrSet[T], item : T) -> Unit {
  match self.adds.get(item) {
    Some(tags) =>
      for tag in tags {
        self.tombstones[tag] = true
      }
    None => ()
  }
}

///|
/// Return true when at least one live tag exists for the element.
pub fn[T : Eq + Hash] OrSet::contains(self : OrSet[T], item : T) -> Bool {
  match self.adds.get(item) {
    Some(tags) => {
      for tag in tags {
        if !self.tombstones.get(tag).unwrap_or(false) {
          return true
        }
      }
      false
    }
    None => false
  }
}

///|
/// Return the live elements of the set.
pub fn[T : Eq + Hash] OrSet::elements(self : OrSet[T]) -> Array[T] {
  let out : Array[T] = []
  for item, _ in self.adds {
    if self.contains(item) {
      out.push(item)
    }
  }
  out
}

///|
/// Join live adds and tombstones, keeping sequence counters ahead.
pub fn[T : Eq + Hash] OrSet::merge(
  self : OrSet[T],
  other : OrSet[T],
) -> OrSet[T] {
  let tombstones : Map[OrTag, Bool] = Map([])
  for t, v in self.tombstones {
    if v {
      tombstones[t] = true
    }
  }
  for t, v in other.tombstones {
    if v {
      tombstones[t] = true
    }
  }
  let adds : Map[T, Array[OrTag]] = Map([])
  let add_tags = fn(src : Map[T, Array[OrTag]]) {
    for item, tags in src {
      let dst = adds.get(item).unwrap_or([])
      for tag in tags {
        if !tombstones.get(tag).unwrap_or(false) && !dst.contains(tag) {
          dst.push(tag)
        }
      }
      if dst.length() > 0 {
        adds[item] = dst
      }
    }
  }
  add_tags(self.adds)
  add_tags(other.adds)
  let next_seq = if self.next_seq >= other.next_seq {
    self.next_seq
  } else {
    other.next_seq
  }
  { adds, tombstones, next_seq, }
}

///|
pub impl[T : Eq + Hash] @spec.Crdt for OrSet[T] with fn merge(self, other) {
  self.merge(other)
}

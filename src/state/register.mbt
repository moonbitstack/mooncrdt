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

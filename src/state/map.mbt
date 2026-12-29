///|
/// One key entry in a last-writer-wins map holding an optional value and clock.
#derive(Eq, Debug)
pub struct LwwEntry[V] {
  value : V?
  hlc : @spec.Hlc
}

///|
/// Last-writer-wins map with per-key tombstones ordered by hybrid logical clock.
#derive(Debug)
pub struct LwwMap[K, V] {
  entries : Map[K, LwwEntry[V]]
}

///|
pub impl[K : Eq + Hash, V : Eq] Eq for LwwMap[K, V] with fn equal(self, other) {
  self.entries == other.entries
}

///|
/// Create an empty last-writer-wins map.
pub fn[K : Eq + Hash, V] LwwMap::new() -> LwwMap[K, V] {
  { entries: Map([]), }
}

///|
/// Set `key` to `value` when absent or when `hlc` is strictly newer.
pub fn[K : Eq + Hash, V] LwwMap::put(
  self : LwwMap[K, V],
  key : K,
  value : V,
  hlc : @spec.Hlc,
) -> Unit {
  match self.entries.get(key) {
    Some(cur) =>
      if hlc > cur.hlc {
        self.entries[key] = { value: Some(value), hlc, }
      }
    None => self.entries[key] = { value: Some(value), hlc, }
  }
}

///|
/// Tombstone `key` when absent or when `hlc` is strictly newer.
pub fn[K : Eq + Hash, V] LwwMap::delete(
  self : LwwMap[K, V],
  key : K,
  hlc : @spec.Hlc,
) -> Unit {
  match self.entries.get(key) {
    Some(cur) => if hlc > cur.hlc { self.entries[key] = { value: None, hlc, } }
    None => self.entries[key] = { value: None, hlc, }
  }
}

///|
/// Return the live value associated with `key`, if present and not tombstoned.
#alias("_[_]")
pub fn[K : Eq + Hash, V] LwwMap::get(self : LwwMap[K, V], key : K) -> V? {
  match self.entries.get(key) {
    Some(entry) => entry.value
    None => None
  }
}

///|
/// Return true when `key` holds a live value.
pub fn[K : Eq + Hash, V] LwwMap::contains(self : LwwMap[K, V], key : K) -> Bool {
  match self.entries.get(key) {
    Some(entry) => entry.value is Some(_)
    None => false
  }
}

///|
/// Return all live keys currently present in the map.
pub fn[K, V] LwwMap::keys(self : LwwMap[K, V]) -> Array[K] {
  let out : Array[K] = []
  for k, entry in self.entries {
    if entry.value is Some(_) {
      out.push(k)
    }
  }
  out
}

///|
/// Return the count of live keys in the map.
pub fn[K, V] LwwMap::len(self : LwwMap[K, V]) -> Int32 {
  let mut count = 0
  for _, entry in self.entries {
    if entry.value is Some(_) {
      count = count + 1
    }
  }
  count
}

///|
/// Iterate over live `(key, value)` pairs.
pub fn[K : Eq + Hash, V] LwwMap::iter2(self : LwwMap[K, V]) -> Iter2[K, V] {
  let pairs : Map[K, V] = Map([])
  for k, entry in self.entries {
    match entry.value {
      Some(v) => pairs[k] = v
      None => ()
    }
  }
  pairs.iter2()
}

///|
/// Remove tombstones whose logical wall time is covered by `stable_vv`
/// (strictly below the minimum wall time marker stored in `stable_vv` for that replica).
pub fn[K : Eq + Hash, V] LwwMap::compact_tombstones(
  self : LwwMap[K, V],
  stable_vv : @spec.VersionVector,
) -> Int32 {
  let drop : Array[K] = []
  for k, entry in self.entries {
    if entry.value is None &&
      entry.hlc.wall_ms <= stable_vv.get(entry.hlc.replica) {
      drop.push(k)
    }
  }
  for k in drop {
    self.entries.remove(k)
  }
  drop.length()
}

///|
/// Join two maps by retaining the entry with the newer clock for each key.
pub fn[K : Eq + Hash, V] LwwMap::merge(
  self : LwwMap[K, V],
  other : LwwMap[K, V],
) -> LwwMap[K, V] {
  let out : Map[K, LwwEntry[V]] = Map([])
  for k, entry in self.entries {
    out[k] = entry
  }
  for k, entry in other.entries {
    match out.get(k) {
      Some(cur) => if entry.hlc > cur.hlc { out[k] = entry }
      None => out[k] = entry
    }
  }
  { entries: out, }
}

///|
pub impl[K : Eq + Hash, V] @spec.Crdt for LwwMap[K, V] with fn merge(
  self,
  other,
) {
  self.merge(other)
}

///|
/// Recursive observed-remove map where concurrent updates to the same key
/// merge deeply via the value's `@spec.Crdt` join-semilattice.
#derive(Debug)
pub struct OrMap[K, V] {
  entries : Map[K, V]
  dots : Map[K, Array[@spec.Dot]]
  ctx : @spec.DotContext
}

///|
/// Create an empty nested observed-remove map.
pub fn[K : Eq + Hash, V] OrMap::new() -> OrMap[K, V] {
  { entries: Map([]), dots: Map([]), ctx: @spec.DotContext::new(), }
}

///|
/// Write or update `key` with `value` under a fresh causal dot.
pub fn[K : Eq + Hash, V : @spec.Crdt] OrMap::put(
  self : OrMap[K, V],
  replica : @spec.ReplicaId,
  key : K,
  value : V,
) -> Unit {
  let dot = self.ctx.next_dot(replica)
  let next_val = match self.entries.get(key) {
    Some(cur) => cur.merge(value)
    None => value
  }
  self.entries[key] = next_val
  let list = self.dots.get(key).unwrap_or([])
  list.push(dot)
  self.dots[key] = list
}

///|
/// Remove `key` by discarding its currently observed dots (zero tombstones).
pub fn[K : Eq + Hash, V] OrMap::remove(self : OrMap[K, V], key : K) -> Unit {
  self.entries.remove(key)
  self.dots.remove(key)
}

///|
/// Return the nested CRDT value stored under `key`, if live.
#alias("_[_]")
pub fn[K : Eq + Hash, V] OrMap::get(self : OrMap[K, V], key : K) -> V? {
  self.entries.get(key)
}

///|
/// Return true when `key` is live in the map.
pub fn[K : Eq + Hash, V] OrMap::contains(self : OrMap[K, V], key : K) -> Bool {
  self.entries.contains(key)
}

///|
/// Return all live keys.
pub fn[K, V] OrMap::keys(self : OrMap[K, V]) -> Array[K] {
  let out : Array[K] = []
  for k, _ in self.entries {
    out.push(k)
  }
  out
}

///|
/// Return the count of live keys.
pub fn[K, V] OrMap::len(self : OrMap[K, V]) -> Int32 {
  self.entries.length()
}

///|
/// Join two nested maps recursively, merging surviving values with `Crdt::merge`.
pub fn[K : Eq + Hash, V : @spec.Crdt] OrMap::merge(
  self : OrMap[K, V],
  other : OrMap[K, V],
) -> OrMap[K, V] {
  let merged_dots = merge_dot_map(self.dots, self.ctx, other.dots, other.ctx)
  let merged_entries : Map[K, V] = Map([])
  for k, dots in merged_dots {
    if dots.length() == 0 {
      continue
    }
    match (self.entries.get(k), other.entries.get(k)) {
      (Some(lv), Some(rv)) => merged_entries[k] = lv.merge(rv)
      (Some(lv), None) => merged_entries[k] = lv
      (None, Some(rv)) => merged_entries[k] = rv
      (None, None) => ()
    }
  }
  {
    entries: merged_entries,
    dots: merged_dots,
    ctx: self.ctx.merge(other.ctx),
  }
}

///|
pub impl[K : Eq + Hash, V : @spec.Crdt] @spec.Crdt for OrMap[K, V] with fn merge(
  self,
  other,
) {
  self.merge(other)
}

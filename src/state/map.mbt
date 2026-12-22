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

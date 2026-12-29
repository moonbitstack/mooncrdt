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

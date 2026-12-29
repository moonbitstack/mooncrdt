///|
/// Stable identifier of one replica.
#derive(Eq, Compare, Hash, Debug)
pub struct ReplicaId {
  id : String
}

///|
/// Create a replica identifier from a string.
pub fn ReplicaId::new(id : String) -> ReplicaId {
  { id, }
}

///|
/// Return the wrapped identifier string.
pub fn ReplicaId::as_str(self : ReplicaId) -> String {
  self.id
}

///|
/// Mutable Lamport logical clock.
#derive(Eq, Debug)
pub struct LamportClock {
  mut time : UInt64
}

///|
/// Create a clock starting at `initial` (defaults to zero).
pub fn LamportClock::new(initial~ : UInt64 = 0UL) -> LamportClock {
  { time: initial, }
}

///|
/// Advance the clock by one tick and return the new time.
pub fn LamportClock::tick(self : LamportClock) -> UInt64 {
  self.time = self.time + 1UL
  self.time
}

///|
/// Advance past a remote timestamp and return the next local time.
pub fn LamportClock::observe(self : LamportClock, remote : UInt64) -> UInt64 {
  let base = if self.time >= remote { self.time } else { remote }
  self.time = base + 1UL
  self.time
}

///|
/// Return the current clock value without advancing it.
pub fn LamportClock::now(self : LamportClock) -> UInt64 {
  self.time
}

///|
/// Hybrid logical clock ordered by wall time, logical counter, then replica id.
#derive(Eq, Compare, Debug)
pub struct Hlc {
  wall_ms : UInt64
  logical : UInt32
  replica : ReplicaId
}

///|
/// Construct a hybrid logical clock value.
pub fn Hlc::new(
  replica : ReplicaId,
  wall_ms~ : UInt64 = 0UL,
  logical~ : UInt32 = 0U,
) -> Hlc {
  { wall_ms, logical, replica, }
}

///|
/// Advance the clock using a physical timestamp in milliseconds.
pub fn Hlc::tick(self : Hlc, now_ms : UInt64) -> Hlc {
  if now_ms > self.wall_ms {
    { wall_ms: now_ms, logical: 0U, replica: self.replica, }
  } else {
    {
      wall_ms: self.wall_ms,
      logical: self.logical + 1U,
      replica: self.replica,
    }
  }
}

///|
/// Merge a remote timestamp and local physical time into the next local clock.
pub fn Hlc::receive(self : Hlc, remote : Hlc, now_ms : UInt64) -> Hlc {
  let max_wall = if now_ms >= self.wall_ms && now_ms >= remote.wall_ms {
    now_ms
  } else if self.wall_ms >= remote.wall_ms {
    self.wall_ms
  } else {
    remote.wall_ms
  }
  let next_logical = if max_wall == self.wall_ms && max_wall == remote.wall_ms {
    (if self.logical >= remote.logical { self.logical } else { remote.logical }) +
    1U
  } else if max_wall == self.wall_ms {
    self.logical + 1U
  } else if max_wall == remote.wall_ms {
    remote.logical + 1U
  } else {
    0U
  }
  { wall_ms: max_wall, logical: next_logical, replica: self.replica, }
}

///|
/// Per-replica maximum sequence vector used for delta sync.
#derive(Eq, Debug)
pub struct VersionVector {
  entries : Map[String, UInt64]
}

///|
/// Create an empty version vector.
pub fn VersionVector::new() -> VersionVector {
  { entries: Map([]), }
}

///|
/// Return the recorded sequence for a replica, or zero when absent.
pub fn VersionVector::get(self : VersionVector, replica : ReplicaId) -> UInt64 {
  self.entries.get(replica.id).unwrap_or(0UL)
}

///|
/// Raise the recorded sequence for a replica when `seq` is larger.
pub fn VersionVector::set(
  self : VersionVector,
  replica : ReplicaId,
  seq : UInt64,
) -> Unit {
  let cur = self.get(replica)
  if seq > cur {
    self.entries[replica.id] = seq
  }
}

///|
/// Increment and return the sequence for a replica.
pub fn VersionVector::increment(
  self : VersionVector,
  replica : ReplicaId,
) -> UInt64 {
  let next = self.get(replica) + 1UL
  self.entries[replica.id] = next
  next
}

///|
/// Join two version vectors by taking the per-replica maximum.
pub fn VersionVector::merge(
  self : VersionVector,
  other : VersionVector,
) -> VersionVector {
  let merged : Map[String, UInt64] = Map([])
  for k, v in self.entries {
    merged[k] = v
  }
  for k, v in other.entries {
    let prev = merged.get(k).unwrap_or(0UL)
    if v > prev {
      merged[k] = v
    }
  }
  { entries: merged, }
}

///|
/// Return true when this vector covers every entry in `other`.
pub fn VersionVector::dominates(
  self : VersionVector,
  other : VersionVector,
) -> Bool {
  for k, v in other.entries {
    if self.entries.get(k).unwrap_or(0UL) < v {
      return false
    }
  }
  true
}

///|
/// Return replica entries sorted by replica id.
pub fn VersionVector::to_entries(
  self : VersionVector,
) -> Array[(String, UInt64)] {
  let out : Array[(String, UInt64)] = []
  for k, v in self.entries {
    out.push((k, v))
  }
  out.sort_by(fn(a, b) { a.0.compare(b.0) })
  out
}

///|
/// Join-semilattice merge contract shared by CRDT values.
pub(open) trait Crdt {
  fn merge(Self, Self) -> Self
}

///|
/// Ephemeral presence, cursor, or selection state published by one replica.
#derive(Eq, Debug)
pub(all) struct PeerState {
  replica : @spec.ReplicaId
  clock : UInt64
  updated_ms : UInt64
  payload : String
}

///|
/// Ephemeral awareness table tracking active collaborator states with expiry.
#derive(Eq, Debug)
pub struct Awareness {
  states : Map[String, PeerState]
}

///|
/// Create an empty awareness table.
pub fn Awareness::new() -> Awareness {
  { states: Map([]), }
}

///|
/// Update and return the local peer state with a strictly advancing clock.
pub fn Awareness::set_local(
  self : Awareness,
  replica : @spec.ReplicaId,
  payload : String,
  now_ms : UInt64,
) -> PeerState {
  let key = replica.as_str()
  let next_clock = match self.states.get(key) {
    Some(prev) => prev.clock + 1UL
    None => 1UL
  }
  let st : PeerState = {
    replica,
    clock: next_clock,
    updated_ms: now_ms,
    payload,
  }
  self.states[key] = st
  st
}

///|
/// Apply a peer state update when absent or strictly newer by clock.
pub fn Awareness::apply(self : Awareness, state : PeerState) -> Bool {
  let key = state.replica.as_str()
  match self.states.get(key) {
    Some(prev) =>
      if state.clock > prev.clock {
        self.states[key] = state
        true
      } else {
        false
      }
    None => {
      self.states[key] = state
      true
    }
  }
}

///|
/// Explicitly remove a replica from the awareness table.
pub fn Awareness::remove(self : Awareness, replica : @spec.ReplicaId) -> Unit {
  self.states.remove(replica.as_str())
}

///|
/// Return the currently stored state for `replica`, if present.
pub fn Awareness::get(
  self : Awareness,
  replica : @spec.ReplicaId,
) -> PeerState? {
  self.states.get(replica.as_str())
}

///|
/// Remove and return peers whose age exceeds `ttl_ms` relative to `now_ms`.
pub fn Awareness::prune_expired(
  self : Awareness,
  now_ms : UInt64,
  ttl_ms : UInt64,
) -> Array[@spec.ReplicaId] {
  let expired : Array[@spec.ReplicaId] = []
  for _, st in self.states {
    if now_ms > st.updated_ms && now_ms - st.updated_ms > ttl_ms {
      expired.push(st.replica)
    }
  }
  for rep in expired {
    self.states.remove(rep.as_str())
  }
  expired.sort_by(fn(a, b) { Compare::compare(a, b) })
  expired
}

///|
/// Return all active peer states sorted by replica identifier.
pub fn Awareness::active(self : Awareness) -> Array[PeerState] {
  let out : Array[PeerState] = []
  for _, st in self.states {
    out.push(st)
  }
  out.sort_by(fn(a, b) { Compare::compare(a.replica, b.replica) })
  out
}

///|
/// Join two awareness tables keeping the newer peer state per replica.
pub fn Awareness::merge(self : Awareness, other : Awareness) -> Awareness {
  let out = Awareness::new()
  for _, st in self.states {
    ignore(out.apply(st))
  }
  for _, st in other.states {
    ignore(out.apply(st))
  }
  out
}

///|
pub impl @spec.Crdt for Awareness with fn merge(self, other) {
  self.merge(other)
}

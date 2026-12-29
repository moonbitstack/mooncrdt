///|
/// Causal event dot pairing a replica identifier with a strictly monotonic counter.
#derive(Eq, Compare, Hash, Debug)
pub struct Dot {
  replica : ReplicaId
  seq : UInt64
}

///|
/// Construct a causal event dot.
pub fn Dot::new(replica : ReplicaId, seq : UInt64) -> Dot {
  { replica, seq, }
}

///|
/// Compact causal context storing a contiguous version vector prefix (`cc`)
/// plus out-of-order discrete dots (`cloud`) that collapse automatically once gaps fill.
#derive(Eq, Debug)
pub struct DotContext {
  cc : Map[String, UInt64]
  cloud : Map[String, Array[UInt64]]
}

///|
/// Create an empty causal dot context.
pub fn DotContext::new() -> DotContext {
  { cc: Map([]), cloud: Map([]), }
}

///|
/// Clone this causal dot context deeply.
pub fn DotContext::copy(self : DotContext) -> DotContext {
  let cc : Map[String, UInt64] = Map([])
  for k, v in self.cc {
    cc[k] = v
  }
  let cloud : Map[String, Array[UInt64]] = Map([])
  for k, arr in self.cloud {
    cloud[k] = arr.copy()
  }
  { cc, cloud, }
}

///|
/// Return true when `dot` has been observed by this context.
pub fn DotContext::has(self : DotContext, dot : Dot) -> Bool {
  if dot.seq == 0UL {
    return false
  }
  let key = dot.replica.as_str()
  let prefix = self.cc.get(key).unwrap_or(0UL)
  if dot.seq <= prefix {
    return true
  }
  match self.cloud.get(key) {
    Some(arr) => arr.contains(dot.seq)
    None => false
  }
}

///|
/// Return the highest contiguous sequence observed for `replica`.
pub fn DotContext::max_seq(self : DotContext, replica : ReplicaId) -> UInt64 {
  let key = replica.as_str()
  let mut best = self.cc.get(key).unwrap_or(0UL)
  match self.cloud.get(key) {
    Some(arr) =>
      for s in arr {
        if s > best {
          best = s
        }
      }
    None => ()
  }
  best
}

///|
/// Allocate and record the next sequential dot for `replica`.
pub fn DotContext::next_dot(self : DotContext, replica : ReplicaId) -> Dot {
  let key = replica.as_str()
  let next = self.max_seq(replica) + 1UL
  let dot : Dot = { replica, seq: next, }
  if next == self.cc.get(key).unwrap_or(0UL) + 1UL {
    self.cc[key] = next
    self.compact_replica(key)
  } else {
    self.add(dot)
  }
  dot
}

///|
fn DotContext::compact_replica(self : DotContext, key : String) -> Unit {
  match self.cloud.get(key) {
    None => ()
    Some(arr) => {
      arr.sort_by(fn(a, b) { a.compare(b) })
      let mut prefix = self.cc.get(key).unwrap_or(0UL)
      let rest : Array[UInt64] = []
      for s in arr {
        if s <= prefix {
          continue
        } else if s == prefix + 1UL {
          prefix = s
        } else {
          rest.push(s)
        }
      }
      if prefix > 0UL {
        self.cc[key] = prefix
      }
      if rest.length() == 0 {
        self.cloud.remove(key)
      } else {
        self.cloud[key] = rest
      }
    }
  }
}

///|
/// Record `dot` into the context and collapse contiguous gaps immediately.
pub fn DotContext::add(self : DotContext, dot : Dot) -> Unit {
  if dot.seq == 0UL {
    return
  }
  let key = dot.replica.as_str()
  let prefix = self.cc.get(key).unwrap_or(0UL)
  if dot.seq <= prefix {
    return
  }
  if dot.seq == prefix + 1UL {
    self.cc[key] = dot.seq
    self.compact_replica(key)
    return
  }
  let arr = self.cloud.get(key).unwrap_or([])
  if !arr.contains(dot.seq) {
    arr.push(dot.seq)
    self.cloud[key] = arr
  }
  self.compact_replica(key)
}

///|
/// Collapse all contiguous cloud dots into the version vector prefix.
pub fn DotContext::compact(self : DotContext) -> Unit {
  let keys : Array[String] = []
  for k, _ in self.cloud {
    keys.push(k)
  }
  for k in keys {
    self.compact_replica(k)
  }
}

///|
/// Join two causal dot contexts by merging prefixes and clouds, then compacting.
pub fn DotContext::merge(self : DotContext, other : DotContext) -> DotContext {
  let out = self.copy()
  for k, v in other.cc {
    let cur = out.cc.get(k).unwrap_or(0UL)
    if v > cur {
      out.cc[k] = v
    }
  }
  for k, arr in other.cloud {
    let rep = ReplicaId::new(k)
    for s in arr {
      out.add({ replica: rep, seq: s, })
    }
  }
  out.compact()
  out
}

///|
/// Return the number of uncompacted discrete dots currently in the cloud.
pub fn DotContext::cloud_len(self : DotContext) -> Int32 {
  let mut total = 0
  for _, arr in self.cloud {
    total = total + arr.length()
  }
  total
}

///|
/// Export the contiguous prefix as a `VersionVector`.
pub fn DotContext::to_vv(self : DotContext) -> VersionVector {
  let vv = VersionVector::new()
  for k, v in self.cc {
    vv.set(ReplicaId::new(k), v)
  }
  vv
}

///|
pub impl Crdt for DotContext with fn merge(self, other) {
  self.merge(other)
}

///|
/// Open delta-state CRDT contract allowing incremental delta merges without
/// requiring full-state exchange.
pub(open) trait DeltaCrdt {
  fn merge_delta(Self, Self) -> Self
  fn reset_delta(Self) -> Unit
}

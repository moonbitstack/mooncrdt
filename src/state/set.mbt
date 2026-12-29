///|
/// Unique add tag pairing a replica id with a sequence number.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct OrTag {
  replica : String
  seq : UInt64
}

///|
/// Optimized add-wins observed-remove set backed by a compact `DotContext`.
/// Removed elements drop their dots immediately; the causal context prevents
/// stale remote adds from resurrecting them without accumulating tombstones.
#derive(Debug)
pub struct OrSet[T] {
  adds : Map[T, Array[@spec.Dot]]
  ctx : @spec.DotContext
}

///|
/// Create an empty observed-remove set.
pub fn[T : Eq + Hash] OrSet::new() -> OrSet[T] {
  { adds: Map([]), ctx: @spec.DotContext::new(), }
}

///|
/// Add an element under a fresh causal dot for the replica.
pub fn[T : Eq + Hash] OrSet::add(
  self : OrSet[T],
  replica : @spec.ReplicaId,
  item : T,
) -> Unit {
  let dot = self.ctx.next_dot(replica)
  let list = self.adds.get(item).unwrap_or([])
  list.push(dot)
  self.adds[item] = list
}

///|
/// Remove all currently observed dots for `item` without storing tombstones.
pub fn[T : Eq + Hash] OrSet::remove(self : OrSet[T], item : T) -> Unit {
  self.adds.remove(item)
}

///|
/// Return true when at least one live dot exists for the element.
pub fn[T : Eq + Hash] OrSet::contains(self : OrSet[T], item : T) -> Bool {
  match self.adds.get(item) {
    Some(dots) => dots.length() > 0
    None => false
  }
}

///|
/// Return the number of live elements in the set.
pub fn[T] OrSet::len(self : OrSet[T]) -> Int32 {
  let mut count = 0
  for _, dots in self.adds {
    if dots.length() > 0 {
      count = count + 1
    }
  }
  count
}

///|
/// Return the live elements of the set.
pub fn[T] OrSet::elements(self : OrSet[T]) -> Array[T] {
  let out : Array[T] = []
  for item, dots in self.adds {
    if dots.length() > 0 {
      out.push(item)
    }
  }
  out
}

///|
/// Iterate over the live elements of the set.
pub fn[T] OrSet::iter(self : OrSet[T]) -> Iter[T] {
  self.elements().iter()
}

///|
/// Return a copy of the underlying causal dot context.
pub fn[T] OrSet::context(self : OrSet[T]) -> @spec.DotContext {
  self.ctx.copy()
}

///|
/// Join two observed-remove sets using causal context dominance (zero tombstones).
pub fn[T : Eq + Hash] OrSet::merge(
  self : OrSet[T],
  other : OrSet[T],
) -> OrSet[T] {
  let merged_adds : Map[T, Array[@spec.Dot]] = Map([])
  // A dot survives if it is in both sets, or in one set and unseen by the other's ctx.
  for item, dots in self.adds {
    let other_dots = other.adds.get(item).unwrap_or([])
    let kept : Array[@spec.Dot] = []
    for d in dots {
      if other_dots.contains(d) || !other.ctx.has(d) {
        if !kept.contains(d) {
          kept.push(d)
        }
      }
    }
    if kept.length() > 0 {
      merged_adds[item] = kept
    }
  }
  for item, dots in other.adds {
    let self_dots = self.adds.get(item).unwrap_or([])
    let kept = merged_adds.get(item).unwrap_or([])
    for d in dots {
      if self_dots.contains(d) || !self.ctx.has(d) {
        if !kept.contains(d) {
          kept.push(d)
        }
      }
    }
    if kept.length() > 0 {
      merged_adds[item] = kept
    }
  }
  { adds: merged_adds, ctx: self.ctx.merge(other.ctx), }
}

///|
pub impl[T : Eq + Hash] @spec.Crdt for OrSet[T] with fn merge(self, other) {
  self.merge(other)
}

///|
/// Remove-wins observed-remove set backed by a causal `DotContext`.
/// When an element is concurrently added and removed, remove takes precedence.
#derive(Debug)
pub struct RwSet[T] {
  adds : Map[T, Array[@spec.Dot]]
  rems : Map[T, Array[@spec.Dot]]
  ctx : @spec.DotContext
}

///|
/// Create an empty remove-wins set.
pub fn[T : Eq + Hash] RwSet::new() -> RwSet[T] {
  { adds: Map([]), rems: Map([]), ctx: @spec.DotContext::new(), }
}

///|
/// Add `item` under a fresh dot, clearing any locally observed remove dots for it.
pub fn[T : Eq + Hash] RwSet::add(
  self : RwSet[T],
  replica : @spec.ReplicaId,
  item : T,
) -> Unit {
  let dot = self.ctx.next_dot(replica)
  self.rems.remove(item)
  let list = self.adds.get(item).unwrap_or([])
  list.push(dot)
  self.adds[item] = list
}

///|
/// Remove `item` under a fresh dot, overriding concurrent adds on merge.
pub fn[T : Eq + Hash] RwSet::remove(
  self : RwSet[T],
  replica : @spec.ReplicaId,
  item : T,
) -> Unit {
  let dot = self.ctx.next_dot(replica)
  self.adds.remove(item)
  let list = self.rems.get(item).unwrap_or([])
  list.push(dot)
  self.rems[item] = list
}

///|
/// Return true when `item` has live add dots and no overriding remove dots.
pub fn[T : Eq + Hash] RwSet::contains(self : RwSet[T], item : T) -> Bool {
  match self.rems.get(item) {
    Some(r) => if r.length() > 0 { return false }
    None => ()
  }
  match self.adds.get(item) {
    Some(a) => a.length() > 0
    None => false
  }
}

///|
/// Return all live elements in the remove-wins set.
pub fn[T : Eq + Hash] RwSet::elements(self : RwSet[T]) -> Array[T] {
  let out : Array[T] = []
  for item, _ in self.adds {
    if self.contains(item) {
      out.push(item)
    }
  }
  out
}

///|
/// Return the number of live elements in the remove-wins set.
pub fn[T : Eq + Hash] RwSet::len(self : RwSet[T]) -> Int32 {
  self.elements().length()
}

///|
/// Iterate over live elements.
pub fn[T : Eq + Hash] RwSet::iter(self : RwSet[T]) -> Iter[T] {
  self.elements().iter()
}

///|
fn[T : Eq + Hash] merge_dot_map(
  left : Map[T, Array[@spec.Dot]],
  left_ctx : @spec.DotContext,
  right : Map[T, Array[@spec.Dot]],
  right_ctx : @spec.DotContext,
) -> Map[T, Array[@spec.Dot]] {
  let out : Map[T, Array[@spec.Dot]] = Map([])
  for k, dots in left {
    let rd = right.get(k).unwrap_or([])
    let kept : Array[@spec.Dot] = []
    for d in dots {
      if rd.contains(d) || !right_ctx.has(d) {
        if !kept.contains(d) {
          kept.push(d)
        }
      }
    }
    if kept.length() > 0 {
      out[k] = kept
    }
  }
  for k, dots in right {
    let ld = left.get(k).unwrap_or([])
    let kept = out.get(k).unwrap_or([])
    for d in dots {
      if ld.contains(d) || !left_ctx.has(d) {
        if !kept.contains(d) {
          kept.push(d)
        }
      }
    }
    if kept.length() > 0 {
      out[k] = kept
    }
  }
  out
}

///|
/// Join two remove-wins sets; concurrent removes beat concurrent adds.
pub fn[T : Eq + Hash] RwSet::merge(
  self : RwSet[T],
  other : RwSet[T],
) -> RwSet[T] {
  let adds = merge_dot_map(self.adds, self.ctx, other.adds, other.ctx)
  let rems = merge_dot_map(self.rems, self.ctx, other.rems, other.ctx)
  // Remove wins: if any surviving remove dot exists for a key, suppress its adds.
  for k, rdots in rems {
    if rdots.length() > 0 {
      adds.remove(k)
    }
  }
  { adds, rems, ctx: self.ctx.merge(other.ctx), }
}

///|
pub impl[T : Eq + Hash] @spec.Crdt for RwSet[T] with fn merge(self, other) {
  self.merge(other)
}

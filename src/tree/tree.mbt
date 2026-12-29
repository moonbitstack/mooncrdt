///|
/// Destination parent of a node in a movable tree.
#derive(Eq, Debug)
pub(all) enum TreeTarget {
  Root
  Parent(String)
  Trash
}

///|
/// Total-ordered move operation recorded in a movable tree log.
#derive(Eq, Debug)
pub struct MoveOp {
  ts : @spec.Hlc
  node : String
  target : TreeTarget
  meta : String?
}

///|
/// Cycle-free movable tree CRDT using total-order log replay to reject cycles,
/// with incremental in-order fast-path and fractional sibling ordering.
#derive(Eq, Debug)
pub struct MovableTree {
  replica : @spec.ReplicaId
  mut hlc : @spec.Hlc
  log : Array[MoveOp]
  parents : Map[String, TreeTarget]
  metas : Map[String, String]
  orders : Map[String, FracPos]
}

///|
/// Create an empty movable tree for the given replica.
pub fn MovableTree::new(replica : @spec.ReplicaId) -> MovableTree {
  {
    replica,
    hlc: @spec.Hlc::new(replica),
    log: [],
    parents: Map([]),
    metas: Map([]),
    orders: Map([]),
  }
}

///|
fn is_ancestor_in(
  parents : Map[String, TreeTarget],
  ancestor : String,
  descendant : String,
) -> Bool {
  let mut cur = descendant
  let limit = parents.length() + 1
  for _step = 0; _step < limit; _step = _step + 1 {
    match parents.get(cur) {
      Some(TreeTarget::Parent(p)) => {
        if p == ancestor {
          return true
        }
        cur = p
      }
      _ => return false
    }
  }
  false
}

///|
fn MovableTree::apply_single(self : MovableTree, op : MoveOp) -> Unit {
  let would_cycle = match op.target {
    TreeTarget::Parent(p) =>
      p == op.node || is_ancestor_in(self.parents, op.node, p)
    TreeTarget::Root | TreeTarget::Trash => false
  }
  if would_cycle {
    return
  }
  self.parents[op.node] = op.target
  match op.meta {
    Some(m) => self.metas[op.node] = m
    None => ()
  }
}

///|
fn MovableTree::rebuild(self : MovableTree) -> Unit {
  self.parents.clear()
  self.metas.clear()
  self.log.sort_by(fn(a, b) { Compare::compare(a.ts, b.ts) })
  for op in self.log {
    self.apply_single(op)
  }
}

///|
fn MovableTree::has_ts(self : MovableTree, ts : @spec.Hlc) -> Bool {
  for op in self.log {
    if op.ts == ts {
      return true
    }
  }
  false
}

///|
/// Create or attach a node under `parent` (or root when absent).
pub fn MovableTree::create(
  self : MovableTree,
  node : String,
  parent~ : String? = None,
  meta~ : String = "",
  now_ms~ : UInt64 = 1UL,
) -> MoveOp {
  self.hlc = self.hlc.tick(now_ms)
  let target = match parent {
    Some(p) => TreeTarget::Parent(p)
    None => TreeTarget::Root
  }
  let meta_opt : String? = if meta == "" { None } else { Some(meta) }
  let op : MoveOp = { ts: self.hlc, node, target, meta: meta_opt, }
  self.apply(op)
  op
}

///|
/// Move `node` under `parent` (or root when absent).
pub fn MovableTree::move_node(
  self : MovableTree,
  node : String,
  parent : String?,
  now_ms~ : UInt64 = 1UL,
) -> MoveOp {
  self.hlc = self.hlc.tick(now_ms)
  let target = match parent {
    Some(p) => TreeTarget::Parent(p)
    None => TreeTarget::Root
  }
  let op : MoveOp = { ts: self.hlc, node, target, meta: None, }
  self.apply(op)
  op
}

///|
/// Move `node` into the trash, hiding its entire subtree from live views.
pub fn MovableTree::delete(
  self : MovableTree,
  node : String,
  now_ms~ : UInt64 = 1UL,
) -> MoveOp {
  self.hlc = self.hlc.tick(now_ms)
  let op : MoveOp = {
    ts: self.hlc,
    node,
    target: TreeTarget::Trash,
    meta: None,
  }
  self.apply(op)
  op
}

///|
/// Move `node` under `parent` at sibling position `index` using fractional ordering.
pub fn MovableTree::move_at(
  self : MovableTree,
  node : String,
  parent : String?,
  index : Int32,
  now_ms~ : UInt64 = 1UL,
) -> MoveOp {
  let siblings = self.children_of(parent).filter(fn(s) { s != node })
  let pos = if index <= 0 {
    let right = if siblings.length() > 0 {
      self.pos_of(siblings[0])
    } else {
      None
    }
    FracPos::between(None, right, tie=self.replica.as_str())
  } else if index >= siblings.length() {
    let left = self.pos_of(siblings[siblings.length() - 1])
    FracPos::between(left, None, tie=self.replica.as_str())
  } else {
    let left = self.pos_of(siblings[index - 1])
    let right = self.pos_of(siblings[index])
    FracPos::between(left, right, tie=self.replica.as_str())
  }
  self.orders[node] = pos
  self.move_node(node, parent, now_ms~)
}

///|
/// Move `node` immediately before `sibling` under `parent`.
pub fn MovableTree::move_before(
  self : MovableTree,
  node : String,
  parent : String?,
  sibling : String,
  now_ms~ : UInt64 = 1UL,
) -> MoveOp {
  let siblings = self.children_of(parent).filter(fn(s) { s != node })
  let mut idx = 0
  for i = 0; i < siblings.length(); i = i + 1 {
    if siblings[i] == sibling {
      idx = i
      break
    }
  }
  self.move_at(node, parent, idx, now_ms~)
}

///|
/// Move `node` immediately after `sibling` under `parent`.
pub fn MovableTree::move_after(
  self : MovableTree,
  node : String,
  parent : String?,
  sibling : String,
  now_ms~ : UInt64 = 1UL,
) -> MoveOp {
  let siblings = self.children_of(parent).filter(fn(s) { s != node })
  let mut idx = siblings.length()
  for i = 0; i < siblings.length(); i = i + 1 {
    if siblings[i] == sibling {
      idx = i + 1
      break
    }
  }
  self.move_at(node, parent, idx, now_ms~)
}

///|
/// Return the fractional sibling order assigned to `node`, if any.
pub fn MovableTree::pos_of(self : MovableTree, node : String) -> FracPos? {
  self.orders.get(node)
}

///|
/// Apply a remote or local move operation idempotently.
/// Uses an incremental O(depth) fast-path when arriving in timestamp order.
pub fn MovableTree::apply(self : MovableTree, op : MoveOp) -> Unit {
  if self.has_ts(op.ts) {
    return
  }
  let in_order = self.log.length() == 0 ||
    op.ts > self.log[self.log.length() - 1].ts
  self.log.push(op)
  self.hlc = self.hlc.receive(op.ts, op.ts.wall_ms)
  if in_order {
    self.apply_single(op)
  } else {
    self.rebuild()
  }
}

///|
/// Join two movable trees by unioning their move logs and replaying deterministically.
pub fn MovableTree::merge(
  self : MovableTree,
  other : MovableTree,
) -> MovableTree {
  let merged = MovableTree::new(self.replica)
  merged.hlc = if other.hlc > self.hlc { other.hlc } else { self.hlc }
  for op in self.log {
    if !merged.has_ts(op.ts) {
      merged.log.push(op)
    }
  }
  for op in other.log {
    if !merged.has_ts(op.ts) {
      merged.log.push(op)
    }
  }
  for k, p in self.orders {
    merged.orders[k] = p
  }
  for k, p in other.orders {
    match merged.orders.get(k) {
      Some(cur) => if p > cur { merged.orders[k] = p }
      None => merged.orders[k] = p
    }
  }
  merged.rebuild()
  merged
}

///|
pub impl @spec.Crdt for MovableTree with fn merge(self, other) {
  self.merge(other)
}

///|
/// Return the current parent target of `node`, if known.
pub fn MovableTree::parent_of(self : MovableTree, node : String) -> TreeTarget? {
  self.parents.get(node)
}

///|
/// Return the latest metadata string attached to `node`, if any.
pub fn MovableTree::meta_of(self : MovableTree, node : String) -> String? {
  self.metas.get(node)
}

///|
/// Return true when `node` exists and neither it nor any ancestor is trashed.
pub fn MovableTree::is_alive(self : MovableTree, node : String) -> Bool {
  let mut cur = node
  let limit = self.parents.length() + 1
  for _step = 0; _step < limit; _step = _step + 1 {
    match self.parents.get(cur) {
      Some(TreeTarget::Root) => return true
      Some(TreeTarget::Trash) => return false
      Some(TreeTarget::Parent(p)) => cur = p
      None => return false
    }
  }
  false
}

///|
/// Return live direct children under `parent`, ordered by fractional position then name.
pub fn MovableTree::children_of(
  self : MovableTree,
  parent : String?,
) -> Array[String] {
  let want = match parent {
    Some(p) => TreeTarget::Parent(p)
    None => TreeTarget::Root
  }
  let out : Array[String] = []
  for node, target in self.parents {
    if target == want && self.is_alive(node) {
      out.push(node)
    }
  }
  out.sort_by(fn(a, b) {
    match (self.orders.get(a), self.orders.get(b)) {
      (Some(pa), Some(pb)) => {
        let c = Compare::compare(pa, pb)
        if c != 0 {
          c
        } else {
          a.compare(b)
        }
      }
      (Some(_), None) => -1
      (None, Some(_)) => 1
      (None, None) => a.compare(b)
    }
  })
  out
}

///|
/// Return true when `ancestor` appears on the parent chain above `descendant`.
pub fn MovableTree::is_ancestor(
  self : MovableTree,
  ancestor : String,
  descendant : String,
) -> Bool {
  is_ancestor_in(self.parents, ancestor, descendant)
}

///|
/// Verify that no parent chain contains a cycle or self-parent edge.
pub fn MovableTree::is_acyclic(self : MovableTree) -> Bool {
  for node, _ in self.parents {
    let mut cur = node
    let seen : Map[String, Bool] = Map([])
    seen[cur] = true
    let limit = self.parents.length() + 1
    for _step = 0; _step < limit; _step = _step + 1 {
      match self.parents.get(cur) {
        Some(TreeTarget::Parent(p)) => {
          if seen.get(p).unwrap_or(false) {
            return false
          }
          seen[p] = true
          cur = p
        }
        _ => break
      }
    }
  }
  true
}

///|
/// Return a copy of the recorded move operations in replay order.
pub fn MovableTree::ops(self : MovableTree) -> Array[MoveOp] {
  let out : Array[MoveOp] = []
  for op in self.log {
    out.push(op)
  }
  out
}

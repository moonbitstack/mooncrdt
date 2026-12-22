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
/// Cycle-free movable tree CRDT using total-order log replay to reject cycles.
#derive(Eq, Debug)
pub struct MovableTree {
  replica : @spec.ReplicaId
  mut hlc : @spec.Hlc
  log : Array[MoveOp]
  parents : Map[String, TreeTarget]
  metas : Map[String, String]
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
fn MovableTree::rebuild(self : MovableTree) -> Unit {
  self.parents.clear()
  self.metas.clear()
  self.log.sort_by(fn(a, b) { Compare::compare(a.ts, b.ts) })
  for op in self.log {
    let would_cycle = match op.target {
      TreeTarget::Parent(p) =>
        p == op.node || is_ancestor_in(self.parents, op.node, p)
      TreeTarget::Root | TreeTarget::Trash => false
    }
    if would_cycle {
      continue
    }
    self.parents[op.node] = op.target
    match op.meta {
      Some(m) => self.metas[op.node] = m
      None => ()
    }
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
/// Apply a remote or local move operation idempotently and rebuild tree state.
pub fn MovableTree::apply(self : MovableTree, op : MoveOp) -> Unit {
  if self.has_ts(op.ts) {
    return
  }
  self.log.push(op)
  self.hlc = self.hlc.receive(op.ts, op.ts.wall_ms)
  self.rebuild()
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
/// Return sorted live direct children under `parent` (or root when absent).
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
  out.sort_by(fn(a, b) { a.compare(b) })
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

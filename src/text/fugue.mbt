///|
/// Attachment side for a Fugue tree node relative to its parent.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum FugueSide {
  Left
  Right
}

///|
/// One character node in a Fugue maximal non-interleaving sequence tree.
#derive(Eq, Debug)
pub struct FugueNode {
  id : ItemId
  parent : ItemId?
  side : FugueSide
  text : String
  mut deleted : Bool
}

///|
/// Weidner-Kleppmann Fugue collaborative text sequence providing maximal
/// non-interleaving under concurrent forward and backward typing.
#derive(Eq, Debug)
pub struct FugueText {
  replica : @spec.ReplicaId
  vv : @spec.VersionVector
  nodes : Map[ItemId, FugueNode]
  children : Map[ItemId, Array[ItemId]]
  roots : Array[ItemId]
}

///|
/// Create an empty Fugue collaborative text replica.
pub fn FugueText::new(replica : @spec.ReplicaId) -> FugueText {
  {
    replica,
    vv: @spec.VersionVector::new(),
    nodes: Map([]),
    children: Map([]),
    roots: [],
  }
}

///|
fn FugueText::add_child(self : FugueText, node : FugueNode) -> Unit {
  match node.parent {
    None => {
      self.roots.push(node.id)
      self.roots.sort_by(fn(a, b) { Compare::compare(a, b) })
    }
    Some(pid) => {
      let arr = self.children.get(pid).unwrap_or([])
      arr.push(node.id)
      // Left children precede the parent; right children follow. Within each side,
      // order deterministically by ItemId (replica, seq).
      arr.sort_by(fn(a, b) { Compare::compare(a, b) })
      self.children[pid] = arr
    }
  }
}

///|
fn FugueText::traverse_node(
  self : FugueText,
  id : ItemId,
  out : Array[FugueNode],
) -> Unit {
  match self.nodes.get(id) {
    None => ()
    Some(node) => {
      let kids = self.children.get(id).unwrap_or([])
      // Left-side children in ascending id order.
      for kid in kids {
        match self.nodes.get(kid) {
          Some(k) =>
            if k.side == FugueSide::Left {
              self.traverse_node(kid, out)
            }
          None => ()
        }
      }
      out.push(node)
      // Right-side children in descending id order so later concurrent inserts
      // at the same origin stay grouped as contiguous words without interleaving.
      let mut i = kids.length() - 1
      while i >= 0 {
        let kid = kids[i]
        match self.nodes.get(kid) {
          Some(k) =>
            if k.side == FugueSide::Right {
              self.traverse_node(kid, out)
            }
          None => ()
        }
        i = i - 1
      }
    }
  }
}

///|
fn FugueText::ordered_nodes(self : FugueText) -> Array[FugueNode] {
  let out : Array[FugueNode] = []
  let mut i = self.roots.length() - 1
  while i >= 0 {
    self.traverse_node(self.roots[i], out)
    i = i - 1
  }
  out
}

///|
fn FugueText::visible_nodes(self : FugueText) -> Array[FugueNode] {
  let out : Array[FugueNode] = []
  for n in self.ordered_nodes() {
    if !n.deleted {
      out.push(n)
    }
  }
  out
}

///|
/// Integrate one Fugue node idempotently.
pub fn FugueText::integrate(self : FugueText, node : FugueNode) -> Unit {
  match self.nodes.get(node.id) {
    Some(existing) => {
      if node.deleted {
        existing.deleted = true
      }
      return
    }
    None => ()
  }
  self.vv.set(node.id.replica, node.id.seq)
  self.nodes[node.id] = node
  self.add_child(node)
}

///|
/// Insert every character of `content` at visible `index`.
pub fn FugueText::insert(
  self : FugueText,
  index : Int32,
  content : String,
) -> Unit {
  let mut cursor = index
  for ch in content {
    let vis = self.visible_nodes()
    let clamped = if cursor < 0 {
      0
    } else if cursor > vis.length() {
      vis.length()
    } else {
      cursor
    }
    let (parent, side) : (ItemId?, FugueSide) = if clamped == 0 {
      if vis.length() == 0 {
        (None, FugueSide::Right)
      } else {
        (Some(vis[0].id), FugueSide::Left)
      }
    } else {
      let left = vis[clamped - 1]
      (Some(left.id), FugueSide::Right)
    }
    let seq = self.vv.increment(self.replica)
    let node : FugueNode = {
      id: { replica: self.replica, seq, },
      parent,
      side,
      text: ch.to_string(),
      deleted: false,
    }
    self.integrate(node)
    cursor = clamped + 1
  }
}

///|
/// Mark `len` visible characters starting at `index` as deleted.
pub fn FugueText::delete(self : FugueText, index : Int32, len : Int32) -> Unit {
  let vis = self.visible_nodes()
  if index < 0 || len <= 0 || index >= vis.length() {
    return
  }
  let end = if index + len > vis.length() { vis.length() } else { index + len }
  for i = index; i < end; i = i + 1 {
    vis[i].deleted = true
  }
}

///|
/// Return nodes not yet covered by `remote_vv` (plus tombstones) in causal order.
pub fn FugueText::delta_since(
  self : FugueText,
  remote_vv : @spec.VersionVector,
) -> Array[FugueNode] {
  let out : Array[FugueNode] = []
  for _, n in self.nodes {
    if n.id.seq > remote_vv.get(n.id.replica) || n.deleted {
      out.push(n)
    }
  }
  out.sort_by(fn(a, b) {
    let c = a.id.seq.compare(b.id.seq)
    if c != 0 {
      c
    } else {
      Compare::compare(a.id.replica, b.id.replica)
    }
  })
  out
}

///|
/// Apply a delta of Fugue nodes.
pub fn FugueText::apply_delta(
  self : FugueText,
  delta : Array[FugueNode],
) -> Unit {
  for n in delta {
    self.integrate(n)
  }
}

///|
/// Merge all nodes from another Fugue replica.
pub fn FugueText::merge(self : FugueText, other : FugueText) -> Unit {
  let all : Array[FugueNode] = []
  for _, n in other.nodes {
    all.push(n)
  }
  self.apply_delta(all)
}

///|
/// Return the version vector covering integrated nodes.
pub fn FugueText::state_vector(self : FugueText) -> @spec.VersionVector {
  self.vv
}

///|
/// Return the count of visible characters.
pub fn FugueText::len(self : FugueText) -> Int32 {
  self.visible_nodes().length()
}

///|
/// Render the visible text without deleted nodes.
pub fn FugueText::to_string(self : FugueText) -> String {
  let buf = StringBuilder()
  for n in self.visible_nodes() {
    buf.write_string(n.text)
  }
  buf.to_string()
}

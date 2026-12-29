///|
/// Causal frontier identifying the head operation(s) of an event graph.
#derive(Eq, Debug)
pub struct Frontier {
  tips : Array[ItemId]
}

///|
/// Construct a sorted frontier from tip identifiers.
pub fn Frontier::new(tips : Array[ItemId]) -> Frontier {
  let copy = tips.copy()
  copy.sort_by(fn(a, b) { Compare::compare(a, b) })
  { tips: copy, }
}

///|
/// Return the tip identifiers.
pub fn Frontier::tips(self : Frontier) -> Array[ItemId] {
  self.tips.copy()
}

///|
/// Raw edit operation kind stored in an Eg-walker event graph.
#derive(Eq, Debug)
pub(all) enum EgOpKind {
  Ins(String)
  Del
}

///|
/// One causal edit operation in an event graph.
#derive(Eq, Debug)
pub struct EgOp {
  id : ItemId
  parents : Array[ItemId]
  pos : Int32
  kind : EgOpKind
  len : Int32
}

///|
/// Compact causal operation DAG storing raw edit history without permanent CRDT tombstones.
#derive(Eq, Debug)
pub struct OpGraph {
  ops : Map[ItemId, EgOp]
  order : Array[ItemId]
  tips : Array[ItemId]
}

///|
/// Create an empty causal operation graph.
pub fn OpGraph::new() -> OpGraph {
  { ops: Map([]), order: [], tips: [], }
}

///|
/// Insert an operation into the causal graph and update frontier tips.
pub fn OpGraph::add(self : OpGraph, op : EgOp) -> Bool {
  if self.ops.contains(op.id) {
    return false
  }
  self.ops[op.id] = op
  self.order.push(op.id)
  let next_tips : Array[ItemId] = []
  for t in self.tips {
    if !op.parents.contains(t) {
      next_tips.push(t)
    }
  }
  next_tips.push(op.id)
  next_tips.sort_by(fn(a, b) { Compare::compare(a, b) })
  self.tips.clear()
  for t in next_tips {
    self.tips.push(t)
  }
  true
}

///|
/// Return the current frontier of the operation graph.
pub fn OpGraph::frontier(self : OpGraph) -> Frontier {
  Frontier::new(self.tips)
}

///|
/// Return the number of recorded operations.
pub fn OpGraph::len(self : OpGraph) -> Int32 {
  self.order.length()
}

///|
/// Collect the causal ancestor closure of `frontier` in deterministic topological order.
pub fn OpGraph::subgraph_at(self : OpGraph, frontier : Frontier) -> Array[EgOp] {
  let visited : Map[ItemId, Bool] = Map([])
  let stack : Array[ItemId] = frontier.tips.copy()
  while stack.length() > 0 {
    match stack.pop() {
      None => break
      Some(id) => {
        if visited.get(id).unwrap_or(false) {
          continue
        }
        visited[id] = true
        match self.ops.get(id) {
          Some(op) =>
            for p in op.parents {
              if !visited.get(p).unwrap_or(false) {
                stack.push(p)
              }
            }
          None => ()
        }
      }
    }
  }
  let subset : Array[EgOp] = []
  for id, _ in visited {
    match self.ops.get(id) {
      Some(op) => subset.push(op)
      None => ()
    }
  }
  // Topological sort with deterministic ItemId tie-break.
  let emitted : Map[ItemId, Bool] = Map([])
  let out : Array[EgOp] = []
  while out.length() < subset.length() {
    let ready : Array[EgOp] = []
    for op in subset {
      if emitted.get(op.id).unwrap_or(false) {
        continue
      }
      let mut all_done = true
      for p in op.parents {
        if visited.get(p).unwrap_or(false) && !emitted.get(p).unwrap_or(false) {
          all_done = false
          break
        }
      }
      if all_done {
        ready.push(op)
      }
    }
    if ready.length() == 0 {
      break
    }
    ready.sort_by(fn(a, b) { Compare::compare(a.id, b.id) })
    let pick = ready[0]
    emitted[pick.id] = true
    out.push(pick)
  }
  out
}

///|
/// EuroSys 2025 Eg-walker collaborative text document.
/// Stores only the raw causal operation graph and materialized plain text;
/// temporary CRDT metadata is created transiently only during merge or checkout.
#derive(Eq, Debug)
pub struct EgDoc {
  replica : @spec.ReplicaId
  vv : @spec.VersionVector
  graph : OpGraph
  mut text : String
}

///|
/// Create an empty Eg-walker document for `replica`.
pub fn EgDoc::new(replica : @spec.ReplicaId) -> EgDoc {
  { replica, vv: @spec.VersionVector::new(), graph: OpGraph::new(), text: "", }
}

///|
fn replay_ops(ops : Array[EgOp], rep : @spec.ReplicaId) -> String {
  let tmp = FugueText::new(rep)
  for op in ops {
    match op.kind {
      EgOpKind::Ins(s) => tmp.insert(op.pos, s)
      EgOpKind::Del => tmp.delete(op.pos, op.len)
    }
  }
  tmp.to_string()
}

///|
fn apply_ins_str(s : String, pos : Int32, content : String) -> String {
  let chars = s.to_array()
  let clamped = if pos < 0 {
    0
  } else if pos > chars.length() {
    chars.length()
  } else {
    pos
  }
  let buf = StringBuilder()
  for i = 0; i < clamped; i = i + 1 {
    buf.write_char(chars[i])
  }
  buf.write_string(content)
  for i = clamped; i < chars.length(); i = i + 1 {
    buf.write_char(chars[i])
  }
  buf.to_string()
}

///|
fn apply_del_str(s : String, pos : Int32, len : Int32) -> String {
  if len <= 0 {
    return s
  }
  let chars = s.to_array()
  let start = if pos < 0 { 0 } else { pos }
  if start >= chars.length() {
    return s
  }
  let end = if start + len > chars.length() {
    chars.length()
  } else {
    start + len
  }
  let buf = StringBuilder()
  for i = 0; i < start; i = i + 1 {
    buf.write_char(chars[i])
  }
  for i = end; i < chars.length(); i = i + 1 {
    buf.write_char(chars[i])
  }
  buf.to_string()
}

///|
/// Insert `content` at visible offset `pos`, advancing the local frontier.
pub fn EgDoc::insert(self : EgDoc, pos : Int32, content : String) -> EgOp {
  let seq = self.vv.increment(self.replica)
  let id : ItemId = { replica: self.replica, seq, }
  let op : EgOp = {
    id,
    parents: self.graph.frontier().tips(),
    pos,
    kind: EgOpKind::Ins(content),
    len: content.length(),
  }
  ignore(self.graph.add(op))
  self.text = apply_ins_str(self.text, pos, content)
  op
}

///|
/// Delete `len` visible characters starting at `pos`.
pub fn EgDoc::delete(self : EgDoc, pos : Int32, len : Int32) -> EgOp {
  let seq = self.vv.increment(self.replica)
  let id : ItemId = { replica: self.replica, seq, }
  let op : EgOp = {
    id,
    parents: self.graph.frontier().tips(),
    pos,
    kind: EgOpKind::Del,
    len,
  }
  ignore(self.graph.add(op))
  self.text = apply_del_str(self.text, pos, len)
  op
}

///|
/// Return the current causal frontier.
pub fn EgDoc::frontier(self : EgDoc) -> Frontier {
  self.graph.frontier()
}

///|
/// Return all recorded operations in insertion order.
pub fn EgDoc::ops(self : EgDoc) -> Array[EgOp] {
  let out : Array[EgOp] = []
  for id in self.graph.order {
    match self.graph.ops.get(id) {
      Some(op) => out.push(op)
      None => ()
    }
  }
  out
}

///|
/// Merge remote operations into the event graph and transiently replay to converge.
pub fn EgDoc::merge_ops(self : EgDoc, remote_ops : Array[EgOp]) -> Unit {
  let mut changed = false
  for op in remote_ops {
    if self.graph.add(op) {
      self.vv.set(op.id.replica, op.id.seq)
      changed = true
    }
  }
  if changed {
    let ordered = self.graph.subgraph_at(self.graph.frontier())
    self.text = replay_ops(ordered, self.replica)
  }
}

///|
/// Return the current materialized document text (zero permanent CRDT metadata).
pub fn EgDoc::to_string(self : EgDoc) -> String {
  self.text
}

///|
/// Reconstruct the exact historical document text at any past `frontier`.
pub fn EgDoc::checkout(self : EgDoc, frontier : Frontier) -> String {
  let ordered = self.graph.subgraph_at(frontier)
  replay_ops(ordered, self.replica)
}

///|
/// Return operations present in `target` frontier that are not ancestors of `base`.
pub fn EgDoc::diff(
  self : EgDoc,
  base : Frontier,
  target : Frontier,
) -> Array[EgOp] {
  let base_set : Map[ItemId, Bool] = Map([])
  for op in self.graph.subgraph_at(base) {
    base_set[op.id] = true
  }
  let out : Array[EgOp] = []
  for op in self.graph.subgraph_at(target) {
    if !base_set.get(op.id).unwrap_or(false) {
      out.push(op)
    }
  }
  out
}

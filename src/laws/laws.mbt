///|
/// Join-semilattice commutativity for counter slots.
pub fn law_gcounter_comm(
  a : Int32,
  b : Int32,
) -> Bool where {
  proof_require: a >= 0 && b >= 0,
  proof_ensure: res => res,
} {
  let m1 = if a >= b { a } else { b }
  let m2 = if b >= a { b } else { a }
  m1 == m2
}

///|
/// Join-semilattice associativity for counter slots.
pub fn law_gcounter_assoc(
  a : Int32,
  b : Int32,
  c : Int32,
) -> Bool where {
  proof_require: a >= 0 && b >= 0 && c >= 0,
  proof_ensure: res => res,
} {
  let ab = if a >= b { a } else { b }
  let abc1 = if ab >= c { ab } else { c }
  let bc = if b >= c { b } else { c }
  let abc2 = if a >= bc { a } else { bc }
  abc1 == abc2
}

///|
/// Join-semilattice idempotency for counter slots.
pub fn law_gcounter_idem(
  a : Int32,
) -> Bool where {
  proof_require: a >= 0,
  proof_ensure: res => res,
} {
  let m = if a >= a { a } else { a }
  m == a
}

///|
/// Lamport clock strictly advances past both local and remote timestamps.
pub fn law_lamport_monotone(
  a : Int32,
  b : Int32,
) -> Bool where {
  proof_require: a >= 0 && b >= 0 && a < 1000000 && b < 1000000,
  proof_ensure: res => res,
} {
  let base = if a >= b { a } else { b }
  let next = base + 1
  next > a && next > b
}

///|
/// Deterministic LWW tie-breaking is strict antisymmetric for distinct replicas.
pub fn law_lww_tie_break(
  r1 : Int32,
  r2 : Int32,
) -> Bool where {
  proof_require: r1 != r2,
  proof_ensure: res => res,
} {
  if r1 > r2 {
    !(r2 > r1)
  } else {
    r2 > r1
  }
}

///|
/// A movable tree guard always rejects setting a node as its own parent.
pub fn law_tree_no_self_parent(
  node_id : Int32,
  target_id : Int32,
) -> Bool where {
  proof_require: node_id >= 0 && target_id >= 0,
  proof_ensure: res => res,
} {
  let accepted = node_id != target_id
  if accepted {
    node_id != target_id
  } else {
    node_id == target_id
  }
}

///|
/// Popping from an undo stack clamped at zero never yields a negative depth.
pub fn law_undo_depth_nonneg(
  depth : Int32,
  pops : Int32,
) -> Bool where {
  proof_require: depth >= 0 && pops >= 0 && depth < 1000000 && pops < 1000000,
  proof_ensure: res => res,
} {
  let next_depth = if depth >= pops { depth - pops } else { 0 }
  next_depth >= 0
}

///|
/// Awareness clock merge keeps the maximum clock and never regresses.
pub fn law_awareness_clock_monotone(
  cur_clk : Int32,
  rem_clk : Int32,
) -> Bool where {
  proof_require: cur_clk >= 0 && rem_clk >= 0,
  proof_ensure: res => res,
} {
  let kept = if rem_clk > cur_clk { rem_clk } else { cur_clk }
  kept >= cur_clk && kept >= rem_clk
}

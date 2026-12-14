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

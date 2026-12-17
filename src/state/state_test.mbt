///|
fn[T : @spec.Crdt] merge_crdt(left : T, right : T) -> T {
  @spec.Crdt::merge(left, right)
}

///|
fn sample_hlc(id : String, wall : UInt64, logical : UInt32) -> @spec.Hlc {
  @spec.Hlc::new(@spec.ReplicaId::new(id), wall_ms=wall, logical~)
}

///|
fn sorted_ints(items : Array[Int32]) -> Array[Int32] {
  let out = items.copy()
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
test "gcounter_merge_is_a_join_semilattice" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let c = @spec.ReplicaId::new("c")
  let x = @state.GCounter::new()
  x.inc(a, delta=2UL)
  x.inc(b, delta=1UL)
  let y = @state.GCounter::new()
  y.inc(a, delta=3UL)
  y.inc(c, delta=4UL)
  let z = @state.GCounter::new()
  z.inc(b, delta=5UL)
  assert_eq(x.value(), 3UL)
  assert_eq(y.value(), 7UL)
  let xy = x.merge(y)
  let yx = y.merge(x)
  assert_eq(xy, yx)
  assert_eq(merge_crdt(x, y), xy)
  assert_eq(xy.value(), 8UL)
  assert_eq(xy.merge(z), x.merge(y.merge(z)))
  assert_eq(x.merge(x), x)
  assert_eq(xy.merge(x), xy)
  let empty = @state.GCounter::new()
  assert_eq(empty.value(), 0UL)
  assert_eq(empty.merge(x), x)
}

///|
test "pncounter_supports_negative_totals_and_merge" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let p = @state.PNCounter::new()
  assert_eq(p.value(), 0L)
  p.inc(a, delta=10UL)
  p.dec(b, delta=4UL)
  assert_eq(p.value(), 6L)
  p.dec(a)
  p.inc(b)
  assert_eq(p.value(), 6L)
  let q = @state.PNCounter::new()
  q.inc(a, delta=2UL)
  q.dec(b, delta=9UL)
  assert_eq(q.value(), -7L)
  let merged = p.merge(q)
  assert_eq(merged, q.merge(p))
  assert_eq(merged, merge_crdt(p, q))
  // Positive slots join to max(a:10, b:1) = 11, negative slots to max(a:1, b:9) = 10.
  assert_eq(merged.value(), 1L)
}

///|
test "lww_register_keeps_strictly_greater_hlc" {
  let r0 = @state.LwwRegister::new("seed", sample_hlc("a", 1UL, 0U))
  assert_eq(r0.get(), "seed")
  let later = r0.set("later", sample_hlc("a", 2UL, 0U))
  assert_eq(later.get(), "later")
  let stale = later.set("stale", sample_hlc("a", 2UL, 0U))
  assert_eq(stale.get(), "later")
  let equal = later.set("equal", sample_hlc("a", 2UL, 0U))
  assert_eq(equal.get(), "later")
  let winner = @state.LwwRegister::new("winner", sample_hlc("b", 3UL, 0U))
  assert_eq(later.merge(winner).get(), "winner")
  assert_eq(winner.merge(later).get(), "winner")
  assert_eq(later.merge(later).get(), "later")
  assert_eq(merge_crdt(later, winner).get(), "winner")
}

///|
test "mvregister_keeps_concurrent_values_until_dominated" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let base : @state.MvRegister[String] = @state.MvRegister::new()
  let ra = base.set("from-a", a)
  let rb = base.set("from-b", b)
  assert_eq(ra.values().length(), 1)
  let merged = ra.merge(rb)
  assert_eq(merged, rb.merge(ra))
  let vals = merged.values()
  assert_eq(vals.length(), 2)
  assert_true(vals.contains("from-a"))
  assert_true(vals.contains("from-b"))
  let settled = merged.set("settled", a)
  assert_eq(settled.values(), ["settled"])
  assert_eq(settled.merge(merged).values(), ["settled"])
  assert_eq(settled.merge(settled).values(), ["settled"])
  let empty : @state.MvRegister[Int32] = @state.MvRegister::new()
  assert_eq(empty.values(), [])
}

///|
test "orset_remove_observes_only_seen_adds" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let s1 : @state.OrSet[String] = @state.OrSet::new()
  let s2 : @state.OrSet[String] = @state.OrSet::new()
  s1.add(a, "x")
  assert_true(s1.contains("x"))
  s1.remove("x")
  assert_false(s1.contains("x"))
  s1.remove("missing")
  s1.remove("x")
  s2.add(b, "x")
  let merged = s1.merge(s2)
  let reversed = s2.merge(s1)
  assert_true(merged.contains("x"))
  assert_true(reversed.contains("x"))
  assert_eq(merged.elements().length(), 1)
  assert_eq(reversed.elements().length(), 1)
  merged.remove("x")
  assert_false(merged.contains("x"))
  assert_eq(merged.elements(), [])
}

///|
test "orset_duplicate_adds_and_idempotent_merge" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let s1 : @state.OrSet[Int32] = @state.OrSet::new()
  let s2 : @state.OrSet[Int32] = @state.OrSet::new()
  s1.add(a, 1)
  s1.add(a, 1)
  s1.add(a, 2)
  s2.add(b, 2)
  s2.add(b, 3)
  s1.remove(2)
  let merged = s1.merge(s2)
  assert_eq(merged.elements().length(), 3)
  assert_true(merged.contains(1))
  assert_true(merged.contains(2))
  assert_true(merged.contains(3))
  assert_eq(
    sorted_ints(merged.merge(s2).elements()),
    sorted_ints(merged.elements()),
  )
  assert_eq(
    sorted_ints(merged.merge(s1).elements()),
    sorted_ints(merged.elements()),
  )
  assert_eq(merge_crdt(s1, s2).elements().length(), 3)
  // Both replicas agree on the active elements after either merge order.
  let left = s1.merge(s2)
  let right = s2.merge(s1)
  assert_eq(sorted_ints(left.elements()), sorted_ints(right.elements()))
  assert_eq(left.elements().length(), 3)
}

///|
test "orset_merge_keeps_next_seq_unique" {
  let s = @spec.ReplicaId::new("s")
  let t = @spec.ReplicaId::new("t")
  let s1 : @state.OrSet[String] = @state.OrSet::new()
  let s2 : @state.OrSet[String] = @state.OrSet::new()
  s1.add(s, "a")
  s1.add(s, "b")
  s2.add(t, "c")
  let merged = s2.merge(s1)
  // The merged next sequence must stay past the higher counter so a fresh add
  // cannot reuse an existing tag.
  merged.add(s, "d")
  merged.remove("a")
  assert_eq(merged.elements().length(), 3)
  assert_true(merged.contains("b"))
  assert_true(merged.contains("c"))
  assert_true(merged.contains("d"))
  assert_false(merged.contains("a"))
}

///|
test "orset_zero_tombstone_churn_and_iter" {
  let a = @spec.ReplicaId::new("a")
  let s : @state.OrSet[Int32] = @state.OrSet::new()
  for i = 0; i < 300; i = i + 1 {
    s.add(a, i)
    s.remove(i)
  }
  assert_eq(s.len(), 0)
  assert_eq(s.context().cloud_len(), 0)
  assert_eq(s.context().max_seq(a), 300UL)
  s.add(a, 42)
  assert_eq(s.len(), 1)
  let seen : Array[Int32] = []
  for v in s.iter() {
    seen.push(v)
  }
  assert_eq(seen, [42])
}

///|
test "rwset_remove_wins_over_concurrent_add" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let s1 : @state.RwSet[String] = @state.RwSet::new()
  let s2 : @state.RwSet[String] = @state.RwSet::new()
  s1.add(a, "k")
  s2.remove(b, "k")
  let m1 = s1.merge(s2)
  let m2 = s2.merge(s1)
  assert_false(m1.contains("k"))
  assert_false(m2.contains("k"))
  assert_eq(m1.len(), 0)
}

///|
test "ormap_merges_nested_crdts_recursively" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let m1 : @state.OrMap[String, @state.GCounter] = @state.OrMap::new()
  let m2 : @state.OrMap[String, @state.GCounter] = @state.OrMap::new()
  let c1 = @state.GCounter::new()
  c1.inc(a, delta=3UL)
  let c2 = @state.GCounter::new()
  c2.inc(b, delta=7UL)
  m1.put(a, "hits", c1)
  m2.put(b, "hits", c2)
  let merged = m1.merge(m2)
  assert_eq(merged["hits"].unwrap().value(), 10UL)
  assert_eq(merged.len(), 1)
}

///|
test "lwwmap_alias_iter2_and_compact_tombstones" {
  let a = @spec.ReplicaId::new("a")
  let m : @state.LwwMap[String, Int32] = @state.LwwMap::new()
  m.put("x", 1, @spec.Hlc::new(a, wall_ms=10UL))
  m.delete("y", @spec.Hlc::new(a, wall_ms=5UL))
  assert_eq(m["x"], Some(1))
  let mut count = 0
  for k, v in m.iter2() {
    assert_eq(k, "x")
    assert_eq(v, 1)
    count = count + 1
  }
  assert_eq(count, 1)
  let stable = @spec.VersionVector::new()
  stable.set(a, 10UL)
  assert_eq(m.compact_tombstones(stable), 1)
}

///|
test "rga_generic_sequence_converges" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let r1 : @state.Rga[Int32] = @state.Rga::new(a)
  let r2 : @state.Rga[Int32] = @state.Rga::new(b)
  ignore(r1.insert_at(0, 10))
  ignore(r1.insert_at(1, 30))
  r2.apply_delta(r1.delta_since(r2.state_vector()))
  ignore(r1.insert_at(1, 20))
  ignore(r2.insert_at(1, 25))
  let m1 = r1.merge(r2)
  let m2 = r2.merge(r1)
  assert_eq(m1.to_array(), m2.to_array())
  assert_eq(m1.len(), 4)
  assert_true(m1.delete_at(0))
  assert_eq(m1.len(), 3)
  assert_eq(m1[0], Some(20))
}

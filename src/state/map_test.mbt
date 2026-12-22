///|
fn map_hlc(id : String, wall : UInt64, logical : UInt32) -> @spec.Hlc {
  @spec.Hlc::new(@spec.ReplicaId::new(id), wall_ms=wall, logical~)
}

///|
test "lwwmap_put_delete_and_tombstone_ordering" {
  let m : @state.LwwMap[String, String] = @state.LwwMap::new()
  m.put("a", "v1", map_hlc("r1", 10UL, 0U))
  m.put("b", "v2", map_hlc("r1", 11UL, 0U))
  assert_eq(m.get("a"), Some("v1"))
  assert_true(m.contains("b"))
  assert_eq(m.len(), 2)
  // Stale put is ignored.
  m.put("a", "stale", map_hlc("r2", 9UL, 0U))
  assert_eq(m.get("a"), Some("v1"))
  // Equal HLC is ignored.
  m.put("a", "tie", map_hlc("r1", 10UL, 0U))
  assert_eq(m.get("a"), Some("v1"))
  // Newer delete tombstones the key.
  m.delete("a", map_hlc("r2", 12UL, 0U))
  assert_eq(m.get("a"), None)
  assert_false(m.contains("a"))
  assert_eq(m.len(), 1)
  assert_eq(m.keys(), ["b"])
  // Stale put after delete cannot resurrect.
  m.put("a", "ghost", map_hlc("r1", 11UL, 5U))
  assert_eq(m.get("a"), None)
  // Strictly newer put resurrects the key.
  m.put("a", "revived", map_hlc("r1", 20UL, 0U))
  assert_eq(m.get("a"), Some("revived"))
}

///|
test "lwwmap_merge_is_a_join_semilattice" {
  let m1 : @state.LwwMap[String, Int32] = @state.LwwMap::new()
  let m2 : @state.LwwMap[String, Int32] = @state.LwwMap::new()
  let m3 : @state.LwwMap[String, Int32] = @state.LwwMap::new()
  m1.put("x", 1, map_hlc("a", 10UL, 0U))
  m1.put("y", 2, map_hlc("a", 20UL, 0U))
  m2.put("x", 99, map_hlc("b", 15UL, 0U))
  m2.delete("y", map_hlc("b", 12UL, 0U))
  m2.put("z", 3, map_hlc("b", 5UL, 0U))
  m3.put("z", 30, map_hlc("c", 25UL, 0U))
  let j12 = m1.merge(m2)
  let j21 = m2.merge(m1)
  assert_eq(j12, j21)
  assert_eq(j12.get("x"), Some(99))
  assert_eq(j12.get("y"), Some(2))
  assert_eq(j12.get("z"), Some(3))
  assert_eq(j12.merge(m3), m1.merge(m2.merge(m3)))
  assert_eq(j12.merge(j12), j12)
  let via_trait = @spec.Crdt::merge(m1, m2)
  assert_eq(via_trait, j12)
}

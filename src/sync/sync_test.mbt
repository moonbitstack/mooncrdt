///|
test "awareness_tracks_presence_and_prunes_expired" {
  let a = @spec.ReplicaId::new("alice")
  let b = @spec.ReplicaId::new("bob")
  let t1 = @sync.Awareness::new()
  let t2 = @sync.Awareness::new()
  let s1 = t1.set_local(a, "cursor:10", 100UL)
  assert_eq(s1.clock, 1UL)
  // Applying stale state is rejected.
  assert_false(
    t1.apply({ replica: a, clock: 1UL, updated_ms: 99UL, payload: "old", }),
  )
  let s2 = t2.set_local(b, "cursor:25", 500UL)
  assert_true(t1.apply(s2))
  assert_eq(t1.active().length(), 2)
  // Prune peers older than TTL=200 at now=550 -> alice (age 450) expires, bob (age 50) stays.
  let dropped = t1.prune_expired(550UL, 200UL)
  assert_eq(dropped, [a])
  assert_eq(t1.get(a), None)
  assert_eq(t1.get(b), Some(s2))
  let joined = @spec.Crdt::merge(t1, t2)
  assert_eq(joined.get(b), Some(s2))
  t1.remove(b)
  assert_eq(t1.active(), [])
}

///|
test "merkle_digest_and_missing_ranges_locate_sync_gaps" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let c = @spec.ReplicaId::new("c")
  let v1 = @spec.VersionVector::new()
  let v2 = @spec.VersionVector::new()
  v1.set(a, 5UL)
  v1.set(b, 2UL)
  v2.set(a, 5UL)
  v2.set(b, 2UL)
  assert_eq(
    @sync.diff_digests(@sync.digest_vector(v1), @sync.digest_vector(v2)),
    [],
  )
  v1.set(b, 6UL)
  v1.set(c, 3UL)
  let d1 = @sync.digest_vector(v1)
  let d2 = @sync.digest_vector(v2)
  assert_eq(@sync.diff_digests(d1, d2), ["b", "c"])
  assert_eq(@sync.missing_ranges(v1, v2), [("b", 3UL, 6UL), ("c", 1UL, 3UL)])
  assert_eq(@sync.missing_ranges(v2, v1), [])
}

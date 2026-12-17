///|
test "replica_id_exposes_string" {
  let r = @spec.ReplicaId::new("alice")
  assert_eq(r.as_str(), "alice")
  assert_eq(r, @spec.ReplicaId::new("alice"))
  assert_true(r != @spec.ReplicaId::new("bob"))
}

///|
test "lamport_clock_ticks_and_observes" {
  let clock = @spec.LamportClock::new()
  assert_eq(clock.now(), 0UL)
  assert_eq(clock.tick(), 1UL)
  assert_eq(clock.tick(), 2UL)
  assert_eq(clock.observe(10UL), 11UL)
  assert_eq(clock.observe(3UL), 12UL)
  assert_eq(clock.now(), 12UL)
  let seeded = @spec.LamportClock::new(initial=41UL)
  assert_eq(seeded.tick(), 42UL)
}

///|
test "hlc_tick_advances_wall_and_logical" {
  let replica = @spec.ReplicaId::new("a")
  let base = @spec.Hlc::new(replica)
  let first = base.tick(100UL)
  assert_eq(first.wall_ms, 100UL)
  assert_eq(first.logical, 0U)
  let same_wall = first.tick(100UL)
  assert_eq(same_wall.wall_ms, 100UL)
  assert_eq(same_wall.logical, 1U)
  let older_wall = same_wall.tick(50UL)
  assert_eq(older_wall.wall_ms, 100UL)
  assert_eq(older_wall.logical, 2U)
  let later = older_wall.tick(250UL)
  assert_eq(later.wall_ms, 250UL)
  assert_eq(later.logical, 0U)
  assert_true(later > older_wall)
  assert_true(first < same_wall)
}

///|
test "hlc_receive_respects_remote_and_local_causality" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let local_hlc = @spec.Hlc::new(a, wall_ms=100UL, logical=2U)
  let remote_later = @spec.Hlc::new(b, wall_ms=200UL, logical=4U)
  let received = local_hlc.receive(remote_later, 150UL)
  assert_eq(received.wall_ms, 200UL)
  assert_eq(received.logical, 5U)
  assert_eq(received.replica, a)

  let remote_same_wall = @spec.Hlc::new(b, wall_ms=200UL, logical=7U)
  let tie = received.receive(remote_same_wall, 120UL)
  assert_eq(tie.wall_ms, 200UL)
  assert_eq(tie.logical, 8U)

  let local_later = @spec.Hlc::new(a, wall_ms=300UL, logical=1U)
  let remote_early = @spec.Hlc::new(b, wall_ms=200UL, logical=9U)
  let kept = local_later.receive(remote_early, 260UL)
  assert_eq(kept.wall_ms, 300UL)
  assert_eq(kept.logical, 2U)

  let now_wins = local_hlc.receive(remote_later, 400UL)
  assert_eq(now_wins.wall_ms, 400UL)
  assert_eq(now_wins.logical, 0U)
}

///|
test "version_vector_tracks_maxima_and_dominance" {
  let vv = @spec.VersionVector::new()
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  assert_eq(vv.get(a), 0UL)
  assert_eq(vv.increment(a), 1UL)
  assert_eq(vv.increment(a), 2UL)
  vv.set(a, 1UL)
  assert_eq(vv.get(a), 2UL)
  vv.set(b, 5UL)
  assert_eq(vv.get(b), 5UL)

  let other = @spec.VersionVector::new()
  let c = @spec.ReplicaId::new("c")
  other.set(a, 1UL)
  other.set(c, 3UL)
  let merged = vv.merge(other)
  assert_eq(merged.get(a), 2UL)
  assert_eq(merged.get(b), 5UL)
  assert_eq(merged.get(c), 3UL)
  assert_true(merged.dominates(other))
  assert_false(other.dominates(merged))
  assert_true(merged.dominates(merged))
  assert_true(@spec.VersionVector::new().dominates(@spec.VersionVector::new()))
  assert_eq(merged.to_entries(), [("a", 2UL), ("b", 5UL), ("c", 3UL)])
}

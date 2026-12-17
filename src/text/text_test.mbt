///|
test "yata_insert_and_visible_string" {
  let t = @text.YataText::new(@spec.ReplicaId::new("alice"))
  assert_eq(t.to_string(), "")
  t.insert(0, "Hello")
  assert_eq(t.to_string(), "Hello")
  t.insert(5, " world")
  assert_eq(t.to_string(), "Hello world")
  t.insert(0, ">> ")
  assert_eq(t.to_string(), ">> Hello world")
  t.insert(-10, "!")
  assert_eq(t.to_string(), "!>> Hello world")
  t.insert(999, ".")
  assert_eq(t.to_string(), "!>> Hello world.")
  t.insert(3, "é")
  assert_eq(t.to_string(), "!>>é Hello world.")
}

///|
test "yata_delete_ranges_and_out_of_bounds" {
  let t = @text.YataText::new(@spec.ReplicaId::new("a"))
  t.insert(0, "abcdef")
  t.delete(1, 2)
  assert_eq(t.to_string(), "adef")
  t.delete(-1, 2)
  t.delete(4, 1)
  t.delete(100, 5)
  t.delete(0, 0)
  assert_eq(t.to_string(), "adef")
  t.delete(2, 100)
  assert_eq(t.to_string(), "ad")
  t.delete(0, 2)
  assert_eq(t.to_string(), "")
  t.insert(0, "again")
  assert_eq(t.to_string(), "again")
}

///|
test "yata_concurrent_inserts_at_same_index_converge" {
  let t1 = @text.YataText::new(@spec.ReplicaId::new("alice"))
  let t2 = @text.YataText::new(@spec.ReplicaId::new("bob"))
  t1.insert(0, "Hi")
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  assert_eq(t2.to_string(), "Hi")
  t1.insert(2, "!")
  t2.insert(2, "?")
  let d12 = t1.delta_since(t2.state_vector())
  let d21 = t2.delta_since(t1.state_vector())
  t2.apply_delta(d12)
  t1.apply_delta(d21)
  assert_eq(t1.to_string(), t2.to_string())
  assert_eq(t1.to_string(), "Hi?!")
  // Applying the same delta again is idempotent.
  t1.apply_delta(d21)
  assert_eq(t1.to_string(), "Hi?!")
}

///|
test "yata_concurrent_delete_and_insert_converge" {
  let t1 = @text.YataText::new(@spec.ReplicaId::new("a"))
  let t2 = @text.YataText::new(@spec.ReplicaId::new("b"))
  t1.insert(0, "abcd")
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  t1.delete(1, 1)
  t2.insert(2, "X")
  t1.apply_delta(t2.delta_since(t1.state_vector()))
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  assert_eq(t1.to_string(), t2.to_string())
  assert_eq(t1.to_string(), "acXd")
}

///|
test "yata_state_vectors_filter_deltas" {
  let t = @text.YataText::new(@spec.ReplicaId::new("a"))
  t.insert(0, "ab")
  let empty_vv = @spec.VersionVector::new()
  assert_eq(t.delta_since(empty_vv).length(), 2)
  assert_eq(t.state_vector().get(@spec.ReplicaId::new("a")), 2UL)
  let peer = @text.YataText::new(@spec.ReplicaId::new("b"))
  peer.apply_delta(t.delta_since(peer.state_vector()))
  assert_eq(t.delta_since(peer.state_vector()).length(), 0)
  peer.insert(1, "Z")
  let missing = t.delta_since(peer.state_vector())
  assert_eq(missing.length(), 0)
  t.apply_delta(peer.delta_since(t.state_vector()))
  assert_eq(t.to_string(), "aZb")
  peer.apply_delta(t.delta_since(peer.state_vector()))
  assert_eq(peer.to_string(), "aZb")
}

///|
test "yata_merge_is_idempotent_and_commutative" {
  let a = @text.YataText::new(@spec.ReplicaId::new("a"))
  let b = @text.YataText::new(@spec.ReplicaId::new("b"))
  let c = @text.YataText::new(@spec.ReplicaId::new("c"))
  a.insert(0, "root")
  b.apply_delta(a.delta_since(b.state_vector()))
  c.apply_delta(a.delta_since(c.state_vector()))
  b.insert(4, "-b1")
  b.insert(2, "-b2")
  c.insert(4, "-c1")
  c.delete(0, 1)
  let empty_vv = @spec.VersionVector::new()
  let b_full = b.delta_since(empty_vv)
  let c_full = c.delta_since(empty_vv)
  let x = @text.YataText::new(@spec.ReplicaId::new("x"))
  x.apply_delta(b_full)
  x.apply_delta(c_full)
  let first = x.to_string()
  let y = @text.YataText::new(@spec.ReplicaId::new("y"))
  y.apply_delta(c_full)
  y.apply_delta(b_full)
  assert_eq(y.to_string(), first)
  // Deleting the leading "r" is part of the converged state.
  assert_false(first.contains("r"))
  assert_true(first.contains("-b1"))
  assert_true(first.contains("-b2"))
  assert_true(first.contains("-c1"))
  let once = x.to_string()
  x.apply_delta(b_full)
  x.apply_delta(c_full)
  x.merge(b)
  x.merge(c)
  assert_eq(x.to_string(), once)
  assert_eq(once, first)
}

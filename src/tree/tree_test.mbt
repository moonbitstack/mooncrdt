///|
test "movable_tree_create_move_and_trash_subtree" {
  let t = @tree.MovableTree::new(@spec.ReplicaId::new("a"))
  ignore(t.create("docs", meta="folder", now_ms=1UL))
  ignore(t.create("notes", parent=Some("docs"), now_ms=2UL))
  ignore(t.create("todo", parent=Some("notes"), now_ms=3UL))
  assert_true(t.is_alive("todo"))
  assert_true(t.is_ancestor("docs", "todo"))
  assert_eq(t.meta_of("docs"), Some("folder"))
  assert_eq(t.children_of(None), ["docs"])
  assert_eq(t.children_of(Some("docs")), ["notes"])
  assert_true(t.is_acyclic())
  // Trashing a parent hides its whole subtree.
  ignore(t.delete("docs", now_ms=4UL))
  assert_false(t.is_alive("docs"))
  assert_false(t.is_alive("notes"))
  assert_false(t.is_alive("todo"))
  assert_eq(t.children_of(None), [])
}

///|
test "movable_tree_concurrent_moves_never_form_cycles" {
  let t1 = @tree.MovableTree::new(@spec.ReplicaId::new("a"))
  let t2 = @tree.MovableTree::new(@spec.ReplicaId::new("b"))
  let op_a = t1.create("A", now_ms=1UL)
  let op_b = t1.create("B", now_ms=2UL)
  t2.apply(op_a)
  t2.apply(op_b)
  // Concurrent cross-moves: A -> B on replica a, B -> A on replica b.
  let m_ab = t1.move_node("A", Some("B"), now_ms=10UL)
  let m_ba = t2.move_node("B", Some("A"), now_ms=10UL)
  // Apply in both orders and merge via semilattice join.
  t1.apply(m_ba)
  t2.apply(m_ab)
  assert_true(t1.is_acyclic())
  assert_true(t2.is_acyclic())
  assert_eq(t1.parents, t2.parents)
  assert_eq(t1.ops(), t2.ops())
  assert_eq(t1.parent_of("A"), Some(@tree.TreeTarget::Parent("B")))
  assert_eq(t1.parent_of("B"), Some(@tree.TreeTarget::Root))
  // Self-parent move is always ignored.
  ignore(t1.move_node("B", Some("B"), now_ms=20UL))
  assert_true(t1.is_acyclic())
  assert_eq(t1.parent_of("B"), Some(@tree.TreeTarget::Root))
  // Trait merge converges cleanly.
  let joined = @spec.Crdt::merge(t1, t2)
  assert_eq(joined.parents, t1.parents)
  assert_true(joined.is_acyclic())
}

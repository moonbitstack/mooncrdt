///|
test "frac_pos_and_movable_tree_sibling_order" {
  let p0 = @tree.FracPos::initial()
  let p1 = @tree.FracPos::between(Some(p0), None)
  let pm = @tree.FracPos::between(Some(p0), Some(p1))
  assert_true(p0 < pm && pm < p1)
  assert_true(pm.to_string().length() > 0)

  let t = @tree.MovableTree::new(@spec.ReplicaId::new("a"))
  ignore(t.create("first", now_ms=1UL))
  ignore(t.create("second", now_ms=2UL))
  ignore(t.create("third", now_ms=3UL))
  ignore(t.move_at("first", None, 0, now_ms=4UL))
  ignore(t.move_after("third", None, "first", now_ms=5UL))
  ignore(t.move_before("second", None, "third", now_ms=6UL))
  assert_eq(t.children_of(None), ["first", "second", "third"])
  assert_true(t.is_acyclic())
}

///|
test "join_laws_hold_on_non_negative_inputs" {
  assert_true(@laws.law_gcounter_comm(3, 7))
  assert_true(@laws.law_gcounter_assoc(2, 5, 9))
  assert_true(@laws.law_gcounter_idem(42))
  assert_true(@laws.law_lamport_monotone(0, 999999))
  assert_true(@laws.law_lamport_monotone(999999, 0))
  assert_true(@laws.law_lww_tie_break(1, 2))
  assert_true(@laws.law_lww_tie_break(2, 1))
  assert_false(@laws.law_lww_tie_break(1, 1))
}

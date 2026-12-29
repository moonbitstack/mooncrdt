///|
test "yata_rel_pos_survives_remote_prefix_inserts_and_blocks" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let t1 = @text.YataText::new(a)
  let t2 = @text.YataText::new(b)
  t1.insert(0, "hello world")
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  let cursor = t1.rel_pos_at(6) // points at 'w'
  t2.insert(0, "PREFIX: ")
  t1.apply_delta(t2.delta_since(t1.state_vector()))
  assert_eq(t1.resolve_rel_pos(cursor), 14)
  // Cross multiple 64-char blocks.
  for _i = 0; _i < 150; _i = _i + 1 {
    t1.insert(0, "x")
  }
  assert_eq(t1.visible_len(), 169)
}

///|
test "fugue_maximal_non_interleaving_and_convergence" {
  let a = @spec.ReplicaId::new("alice")
  let b = @spec.ReplicaId::new("bob")
  let f1 = @text.FugueText::new(a)
  let f2 = @text.FugueText::new(b)
  f1.insert(0, "Hello ")
  f2.insert(0, "World ")
  f1.merge(f2)
  f2.merge(f1)
  assert_eq(f1.to_string(), f2.to_string())
  let s = f1.to_string()
  assert_true(s == "Hello World " || s == "World Hello ")
}

///|
test "egdoc_merge_checkout_and_diff" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let d1 = @text.EgDoc::new(a)
  let d2 = @text.EgDoc::new(b)
  ignore(d1.insert(0, "Hi"))
  let f0 = d1.frontier()
  d2.merge_ops(d1.ops())
  ignore(d1.insert(2, "!"))
  ignore(d2.insert(2, "?"))
  d1.merge_ops(d2.ops())
  d2.merge_ops(d1.ops())
  assert_eq(d1.to_string(), d2.to_string())
  assert_eq(d1.checkout(f0), "Hi")
  assert_true(d1.diff(f0, d1.frontier()).length() == 2)
}

///|
test "peritext_bias_unformat_and_rich_spans" {
  let a = @spec.ReplicaId::new("a")
  let t = @text.YataText::new(a)
  t.insert(0, "boldlink")
  // Bold expands on trailing insert (Before, After).
  ignore(
    t.format_biased(
      0,
      4,
      "bold",
      "true",
      start_bias=@text.AnchorBias::Before,
      end_bias=@text.AnchorBias::After,
    ),
  )
  // Link does NOT expand on trailing insert (After, Before).
  ignore(
    t.format_biased(
      4,
      4,
      "link",
      "u",
      start_bias=@text.AnchorBias::After,
      end_bias=@text.AnchorBias::Before,
    ),
  )
  t.insert(4, "X")
  assert_eq(t.marks_at(4), [("bold", "true")])
  ignore(t.unformat(0, 2, "bold"))
  assert_eq(t.marks_at(0), [])
  let spans = t.rich_spans()
  assert_true(spans.length() >= 3)
}

///|
test "text_decode_update_enforces_rle_limit" {
  let t = @text.YataText::new(@spec.ReplicaId::new("a"))
  t.insert(0, "abcdefghijklmnop")
  let wire = @text.encode_update(t.delta_since(@spec.VersionVector::new()))
  let tight : @spec.DecodeLimits = {
    max_bytes: 1024,
    max_ops: 100,
    max_rle_run: 4,
    max_depth: 8,
  }
  let limited = match
    (Ok(@text.decode_update(wire[:], limits=tight)) catch { e => Err(e) }) {
    Ok(_) => false
    Err(@text.LimitExceeded(_)) => true
    Err(_) => false
  }
  assert_true(limited)
}

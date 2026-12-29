///|
test "doc_compact_wire_roundtrips_and_shrinks_repeated_keys" {
  let d = @doc.DocCrdt::new(@spec.ReplicaId::new("replica-alpha"))
  for i = 0; i < 12; i = i + 1 {
    d.put(
      "long_repeated_field_name",
      @doc.DocValue::Int(i.to_int64()),
      now_ms=1000UL + i.to_uint64(),
    )
  }
  d.put("negative", @doc.DocValue::Int(-42L), now_ms=1020UL)
  d.put("flag", @doc.DocValue::Bool(true), now_ms=1021UL)
  d.put("empty", @doc.DocValue::Null, now_ms=1022UL)
  d.put("label", @doc.DocValue::Str("ok"), now_ms=1023UL)
  d.delete("empty", now_ms=1024UL)
  let ops = d.delta_since(@spec.VersionVector::new())
  let raw = @doc.encode_delta(ops)
  let compact = @doc.encode_compact(ops)
  assert_true(compact.length() < raw.length())
  let back = @doc.decode_compact(compact[:]) catch { _ => panic() }
  assert_eq(back, ops)
  let bad = match (Ok(@doc.decode_compact(b"XXXX"[:])) catch { e => Err(e) }) {
    Ok(_) => false
    Err(@doc.MalformedDelta(_)) | Err(@doc.LimitExceeded(_)) => true
  }
  assert_true(bad)
}

///|
test "doc_compact_gc_and_events" {
  let a = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
  let b = @doc.DocCrdt::new(@spec.ReplicaId::new("b"))
  a.put("k", @doc.DocValue::Int(1L), now_ms=1UL)
  a.put("k", @doc.DocValue::Int(2L), now_ms=2UL)
  a.put("temp", @doc.DocValue::Str("x"), now_ms=3UL)
  a.delete("temp", now_ms=4UL)
  assert_eq(a.op_count(), 4)
  assert_eq(a.keys(), ["k"])
  let events = b.apply_delta_events(a.delta_since(b.state_vector()))
  assert_eq(events.length(), 1)
  assert_eq(events[0].key, "k")
  assert_eq(events[0].new_value, Some(@doc.DocValue::Int(2L)))
  // Compact drops superseded op for "k" and stable tombstone for "temp".
  let reclaimed = a.compact(a.state_vector())
  assert_eq(reclaimed, 3)
  assert_eq(a.op_count(), 1)
  assert_eq(a.get("k"), Some(@doc.DocValue::Int(2L)))
  assert_eq(a.get("temp"), None)
  // Merging after compaction preserves visible state.
  let c = @doc.DocCrdt::new(@spec.ReplicaId::new("c"))
  c.merge(a)
  assert_eq(c.get("k"), Some(@doc.DocValue::Int(2L)))
  assert_eq(c.get("temp"), None)
}

///|
test "doc_nested_values_json_roundtrip_and_checkout" {
  let a = @spec.ReplicaId::new("a")
  let d = @doc.DocCrdt::new(a)
  d.put("ratio", @doc.DocValue::Float(1.5), now_ms=1UL)
  d.put("raw", @doc.DocValue::Bytes(b"\x01\x02"), now_ms=2UL)
  d.put("cnt", @doc.DocValue::Counter(42L), now_ms=3UL)
  d.put("note", @doc.DocValue::Text("hi"), now_ms=4UL)
  d.put(
    "nested",
    @doc.DocValue::Map([("k", @doc.DocValue::List([@doc.DocValue::Int(7L)]))]),
    now_ms=5UL,
  )
  let vv_mid = @spec.VersionVector::new()
  vv_mid.set(a, 2UL)
  let snap = d.checkout(vv_mid)
  assert_eq(snap.keys(), ["raw", "ratio"])
  let patch = d.diff_patch(vv_mid)
  assert_eq(patch.ops.length(), 3)
  let json = d.to_json()
  let d2 = @doc.DocCrdt::new(@spec.ReplicaId::new("b"))
  d2.from_json(json, now_ms=10UL)
  assert_eq(d2.get("cnt"), Some(@doc.DocValue::Int(42L)))
}

///|
test "doc_mcs1_snapshot_inspect_and_incremental_append" {
  let a = @spec.ReplicaId::new("alice")
  let d = @doc.DocCrdt::new(a)
  for i = 0; i < 40; i = i + 1 {
    d.put(
      "shared_key",
      @doc.DocValue::Int(i.to_int64()),
      now_ms=100UL + i.to_uint64(),
    )
  }
  let base_vv = @spec.VersionVector::new()
  for k, v in d.state_vector().entries {
    base_vv.set(@spec.ReplicaId::new(k), v)
  }
  let snap = @doc.save_snapshot(d)
  let hdr = @doc.inspect_header(snap[:]) catch { _ => panic() }
  assert_eq(hdr.magic, "MCS1")
  assert_eq(hdr.op_count, 40)
  assert_eq(hdr.key_count, 1)
  assert_eq(hdr.rep_count, 1)

  // Append incremental chunk.
  d.put("extra", @doc.DocValue::Str("tail"), now_ms=200UL)
  let inc = @doc.save_incremental(d, base_vv)
  let combined = Buffer()
  combined.write_bytesview(snap[:])
  combined.write_bytesview(inc[:])
  let loaded = @doc.load_snapshot(combined.to_bytes()[:]) catch { _ => panic() }
  assert_eq(loaded.length(), 41)
  assert_eq(loaded[40].key, "extra")
}

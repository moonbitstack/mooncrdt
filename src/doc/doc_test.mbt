///|
fn bytes_of(items : Array[Int32]) -> Bytes {
  let buf = Buffer()
  for item in items {
    buf.write_byte(item.to_byte())
  }
  buf.to_bytes()
}

///|
test "doc_put_get_delete" {
  let d = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
  assert_eq(d.get("missing"), None)
  d.put("title", @doc.DocValue::Str("lattice"), now_ms=10UL)
  d.put("count", @doc.DocValue::Int(7L), now_ms=11UL)
  d.put("draft", @doc.DocValue::Bool(true), now_ms=12UL)
  d.put("empty", @doc.DocValue::Null, now_ms=13UL)
  assert_eq(d.get("title"), Some(@doc.DocValue::Str("lattice")))
  assert_eq(d.get("count"), Some(@doc.DocValue::Int(7L)))
  assert_eq(d.get("draft"), Some(@doc.DocValue::Bool(true)))
  assert_eq(d.get("empty"), Some(@doc.DocValue::Null))
  d.delete("title", now_ms=14UL)
  assert_eq(d.get("title"), None)
  assert_eq(d.get("count"), Some(@doc.DocValue::Int(7L)))
}

///|
test "doc_concurrent_puts_converge_by_hlc" {
  let a = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
  let b = @doc.DocCrdt::new(@spec.ReplicaId::new("b"))
  a.put("k", @doc.DocValue::Str("old"), now_ms=100UL)
  b.put("k", @doc.DocValue::Str("new"), now_ms=200UL)
  a.put("only-a", @doc.DocValue::Bool(false), now_ms=150UL)

  let delta_a = a.delta_since(b.state_vector())
  let delta_b = b.delta_since(a.state_vector())

  let left = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
  left.apply_delta(delta_a)
  left.apply_delta(delta_b)
  let right = @doc.DocCrdt::new(@spec.ReplicaId::new("b"))
  right.apply_delta(delta_b)
  right.apply_delta(delta_a)
  assert_eq(left.get("k"), Some(@doc.DocValue::Str("new")))
  assert_eq(right.get("k"), Some(@doc.DocValue::Str("new")))
  assert_eq(left.get("only-a"), Some(@doc.DocValue::Bool(false)))
  assert_eq(right.get("only-a"), Some(@doc.DocValue::Bool(false)))
  assert_eq(left.ops.length(), right.ops.length())
  assert_eq(left.state_vector().to_entries(), right.state_vector().to_entries())
}

///|
test "doc_delta_since_filters_by_remote_vector" {
  let d = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
  d.put("x", @doc.DocValue::Int(1L), now_ms=10UL)
  d.put("y", @doc.DocValue::Int(2L), now_ms=20UL)
  let empty_vv = @spec.VersionVector::new()
  assert_eq(d.delta_since(empty_vv).length(), 2)
  let peer = @doc.DocCrdt::new(@spec.ReplicaId::new("b"))
  peer.apply_delta(d.delta_since(peer.state_vector()))
  assert_eq(d.delta_since(peer.state_vector()).length(), 0)
  d.put("z", @doc.DocValue::Int(3L), now_ms=30UL)
  let pending = d.delta_since(peer.state_vector())
  assert_eq(pending.length(), 1)
  assert_eq(pending[0].key, "z")
  peer.apply_delta(pending)
  assert_eq(peer.get("z"), Some(@doc.DocValue::Int(3L)))
  assert_eq(peer.delta_since(d.state_vector()), [])
}

///|
test "doc_wire_roundtrip_all_value_kinds" {
  let d = @doc.DocCrdt::new(@spec.ReplicaId::new("alice"))
  d.put("null", @doc.DocValue::Null, now_ms=1UL)
  d.put("true", @doc.DocValue::Bool(true), now_ms=2UL)
  d.put("false", @doc.DocValue::Bool(false), now_ms=3UL)
  d.put("zero", @doc.DocValue::Int(0L), now_ms=4UL)
  d.put("neg", @doc.DocValue::Int(-1234567890123L), now_ms=5UL)
  d.put("big", @doc.DocValue::Int(9223372036854775807L), now_ms=6UL)
  d.put("min", @doc.DocValue::Int(-9223372036854775808L), now_ms=7UL)
  d.put("text", @doc.DocValue::Str("héllo, 世界"), now_ms=8UL)
  d.put("", @doc.DocValue::Str(""), now_ms=9UL)
  d.delete("null", now_ms=10UL)
  let ops = d.delta_since(@spec.VersionVector::new())
  let wire = @doc.encode_delta(ops)
  let back = @doc.decode_delta(wire[:])
  assert_eq(back.length(), ops.length())
  assert_eq(back, ops)
  let again = @doc.encode_delta(back)
  assert_eq(again, wire)
  let target = @doc.DocCrdt::new(@spec.ReplicaId::new("bob"))
  target.apply_delta(back)
  assert_eq(target.get("null"), None)
  assert_eq(target.get("true"), Some(@doc.DocValue::Bool(true)))
  assert_eq(target.get("false"), Some(@doc.DocValue::Bool(false)))
  assert_eq(target.get("zero"), Some(@doc.DocValue::Int(0L)))
  assert_eq(target.get("neg"), Some(@doc.DocValue::Int(-1234567890123L)))
  assert_eq(target.get("big"), Some(@doc.DocValue::Int(9223372036854775807L)))
  assert_eq(target.get("min"), Some(@doc.DocValue::Int(-9223372036854775808L)))
  assert_eq(target.get("text"), Some(@doc.DocValue::Str("héllo, 世界")))
  assert_eq(target.get(""), Some(@doc.DocValue::Str("")))
}

///|
test "doc_wire_encoding_is_stable_for_empty_and_sorted_bytes" {
  let empty = @doc.encode_delta([])
  assert_eq(empty, b"\x00")
  assert_eq(@doc.decode_delta(empty[:]), [])
  let d = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
  d.put("k", @doc.DocValue::Bool(true), now_ms=1UL)
  let wire = @doc.encode_delta(d.delta_since(@spec.VersionVector::new()))
  // op count 1, key len 1 'k', replica len 1 'a', wall 1, logical 0, seq 1, tag 2, bool 1
  assert_eq(wire, b"\x01\x01k\x01a\x01\x00\x01\x02\x01")
}

///|
test "doc_decode_rejects_malformed_wire" {
  fn rejects(bytes : Bytes) -> Bool {
    match (Ok(@doc.decode_delta(bytes[:])) catch { e => Err(e) }) {
      Ok(_) => false
      Err(@doc.MalformedDelta(_)) | Err(@doc.LimitExceeded(_)) => true
    }
  }
  assert_true(rejects(b""))
  assert_true(rejects(b"\x01"))
  assert_true(rejects(b"\x01\x05"))
  // one op without the value tag
  assert_true(rejects(bytes_of([1, 0, 1, 97, 0, 0, 0])))
  // unknown value tag 99
  assert_true(rejects(bytes_of([1, 0, 1, 97, 0, 0, 0, 99])))
  // bool tag without payload
  assert_true(rejects(bytes_of([1, 0, 1, 97, 0, 0, 0, 2])))
  // int tag with truncated LEB128 continuation
  assert_true(rejects(bytes_of([1, 0, 1, 97, 0, 0, 0, 3, 0x80])))
  // string key points past the end of the buffer
  assert_true(rejects(bytes_of([1, 10, 0])))
  // invalid UTF-8 in the key: length 1, byte 0xFF
  assert_true(rejects(bytes_of([1, 1, 255, 1, 97, 0, 0, 0, 0])))
  // string length uses malformed LEB128
  assert_true(rejects(bytes_of([1, 0x80])))
  // null op is valid and round-trips
  let op = @doc.decode_delta(bytes_of([1, 0, 1, 97, 0, 0, 0, 0])) catch {
    _ => panic()
  }
  assert_eq(op.length(), 1)
  assert_eq(op[0].value, None)
}

///|
test "doc_merge_applies_remote_ops_once" {
  let a = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
  let b = @doc.DocCrdt::new(@spec.ReplicaId::new("b"))
  a.put("k", @doc.DocValue::Int(1L), now_ms=10UL)
  b.put("k", @doc.DocValue::Int(2L), now_ms=20UL)
  b.delete("k", now_ms=30UL)
  a.merge(b)
  let first_ops = a.ops.length()
  a.merge(b)
  assert_eq(a.ops.length(), first_ops)
  assert_eq(a.get("k"), None)
  let vv = a.state_vector()
  assert_eq(vv.get(@spec.ReplicaId::new("a")), 1UL)
  assert_eq(vv.get(@spec.ReplicaId::new("b")), 2UL)
}

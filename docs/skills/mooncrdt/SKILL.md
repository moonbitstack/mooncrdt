---
name: mooncrdt
description: Join-semilattice CRDTs (counters, registers, OR-Set, LWW-Map, cycle-free movable tree, document deltas, rich-text marks, undo manager, awareness, Merkle digest sync) in MoonBit.
---

# mooncrdt

Use `@mooncrdt` when replicas edit local state offline and must converge after exchanging deltas without a central coordinator.

## Install and import

<!-- nocheck -->
```bash
moon add moonbitstack/mooncrdt
```

Factory functions live in the root package. Subpackages `mooncrdt/spec`, `mooncrdt/state`, `mooncrdt/doc`, `mooncrdt/text`, `mooncrdt/tree`, `mooncrdt/sync`, and `mooncrdt/laws` are imported through their package names when you reference them with `@spec`, `@state`, `@doc`, `@text`, `@tree`, `@sync`, or `@laws`.

## Common tasks

### Counter, register, and observed-remove set

```moonbit
test "skill_state" {
  let a = @mooncrdt.replica("a")
  let b = @mooncrdt.replica("b")
  let counter = @mooncrdt.pncounter()
  counter.inc(a, delta=3UL)
  counter.dec(b, delta=1UL)
  assert_eq(counter.value(), 2L)

  let older = @spec.Hlc::new(a).tick(10UL)
  let newer = @spec.Hlc::new(b).tick(20UL)
  let reg = @state.LwwRegister::new("draft", older)
  assert_eq(reg.set("final", newer).get(), "final")

  let s1 : @state.OrSet[String] = @mooncrdt.orset()
  let s2 : @state.OrSet[String] = @mooncrdt.orset()
  s1.add(a, "x")
  s1.remove("x")
  s2.add(b, "x")
  assert_true(s1.merge(s2).contains("x"))
}
```

### Document delta sync

```moonbit
test "skill_doc_sync" {
  let d1 = @mooncrdt.doc("r1")
  let d2 = @mooncrdt.doc("r2")
  d1.put("k", @doc.DocValue::Int(7L), now_ms=10UL)
  let wire = @doc.encode_delta(d1.delta_since(d2.state_vector()))
  d2.apply_delta(@doc.decode_delta(wire[:]))
  assert_eq(d2.get("k"), Some(@doc.DocValue::Int(7L)))
}
```

### Collaborative text with deletes

```moonbit
test "skill_text_sync" {
  let t1 = @mooncrdt.text("alice")
  let t2 = @mooncrdt.text("bob")
  t1.insert(0, "hello")
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  t1.delete(1, 1)
  t2.insert(5, "!")
  t1.apply_delta(t2.delta_since(t1.state_vector()))
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  assert_eq(t1.to_string(), t2.to_string())
  assert_eq(t1.to_string(), "hllo!")
}
```

## Rules to remember

- `@doc.decode_delta` raises `DocDecodeError::MalformedDelta(reason)` on truncated or invalid bytes. Decode before applying so a bad payload never mutates a document.
- `OrSet::remove` only tombstones tags the local replica has observed; a concurrent add with a fresh tag survives the merge.
- `YataText::insert` and `YataText::delete` take visible character indices; deleted items remain as tombstones so later deltas can reference them.
- `delta_since` returns causally ordered items for text and state-vector-filtered operations for documents. Exchange deltas in both directions computed before applying either side.
- `state_vector()` returns the document's live version vector; treat it as read-only state.

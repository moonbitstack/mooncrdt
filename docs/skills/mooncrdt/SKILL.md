---
name: mooncrdt
description: Join-semilattice CRDTs, HLC/version vectors, DocCrdt delta sync and YATA collaborative text in MoonBit.
---

# mooncrdt

Use `@mooncrdt` for local-first state replication across replicas without central coordination.

```moonbit
test "skill_doc_sync" {
  let d1 = @mooncrdt.doc("r1")
  let d2 = @mooncrdt.doc("r2")
  d1.put("k", @doc.DocValue::Int(7L), now_ms=10UL)
  let delta = @doc.encode_delta(d1.delta_since(d2.state_vector()))
  d2.apply_delta(@doc.decode_delta(delta[:]))
  assert_eq(d2.get("k"), Some(@doc.DocValue::Int(7L)))
}
```

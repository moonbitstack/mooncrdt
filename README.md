# mooncrdt

Join-semilattice CRDTs (`GCounter`, `PNCounter`, `LwwRegister`, `MvRegister`, `OrSet`), Automerge-style `DocCrdt` with LEB128 delta encoding, and Yjs-style `YataText` collaborative editing with state-vector delta sync.

## Quick Start

```moonbit
test "readme_quick_start" {
  let a = @mooncrdt.replica("a")
  let b = @mooncrdt.replica("b")
  let c1 = @mooncrdt.gcounter()
  let c2 = @mooncrdt.gcounter()
  c1.inc(a, delta=2UL)
  c2.inc(b, delta=3UL)
  assert_eq(c1.merge(c2).value(), 5UL)

  let t1 = @mooncrdt.text("alice")
  let t2 = @mooncrdt.text("bob")
  t1.insert(0, "Hi")
  t2.merge(t1)
  assert_eq(t2.to_string(), "Hi")
}
```

## Conformance

- Strong eventual consistency (commutativity, associativity, idempotence) proved in `src/laws` (`moon prove src/laws`) and checked against `scripts/verify_crdt_ref.py`.
- All 4 targets (`wasm`, `wasm-gc`, `js`, `native`) tested on CI.

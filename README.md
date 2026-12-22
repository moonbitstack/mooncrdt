<p><img src="docs/assets/logo.svg" alt="mooncrdt" width="144"></p>

# mooncrdt

Join-semilattice CRDTs for MoonBit: counters, registers, observed-remove sets, JSON-style documents with LEB128 delta sync, and collaborative text with state-vector deltas.

**[Homepage](https://moonbitstack.github.io/mooncrdt/) · [Guide](https://moonbitstack.github.io/mooncrdt/guide.html) · [API](https://moonbitstack.github.io/mooncrdt/api.html) · [mooncakes](https://mooncakes.io/docs/moonbitstack/mooncrdt)**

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

## Install

<!-- nocheck -->
```bash
moon add moonbitstack/mooncrdt
```

The module has eight packages: `mooncrdt`, `mooncrdt/spec`, `mooncrdt/state`, `mooncrdt/doc`, `mooncrdt/text`, `mooncrdt/tree`, `mooncrdt/sync`, and `mooncrdt/laws`. It compiles to wasm, wasm-gc, js, and native from one dependency set.

## What Is Inside

| Package | Purpose | Key entries |
|:--|:--|:--|
| `mooncrdt` | Factories for replicas, counters, sets, maps, trees, documents, text, undo, and awareness | `replica`, `gcounter`, `pncounter`, `orset`, `lwwmap`, `tree`, `doc`, `text`, `undo`, `awareness` |
| `mooncrdt/spec` | Causal metadata and the merge trait | `ReplicaId`, `LamportClock`, `Hlc`, `VersionVector`, `Crdt` |
| `mooncrdt/state` | State-based CRDT values | `GCounter`, `PNCounter`, `LwwRegister`, `MvRegister`, `OrSet`, `LwwMap` |
| `mooncrdt/doc` | Document CRDT, compaction, events, and binary delta codecs | `DocCrdt`, `DocValue`, `DocOp`, `DocEvent`, `encode_delta`, `decode_delta`, `encode_compact`, `decode_compact` |
| `mooncrdt/text` | Sequence CRDT for text, marks, RLE updates, and undo | `YataText`, `YataItem`, `ItemId`, `TextMark`, `UndoManager`, `encode_update`, `decode_update` |
| `mooncrdt/tree` | Cycle-free movable tree CRDT | `MovableTree`, `MoveOp`, `TreeTarget` |
| `mooncrdt/sync` | Ephemeral awareness and Merkle-style digest sync | `Awareness`, `PeerState`, `MerkleDigest`, `digest_vector`, `diff_digests`, `missing_ranges` |
| `mooncrdt/laws` | Checked join, clock, tree, undo, and awareness laws | `law_gcounter_comm`, `law_lamport_monotone`, `law_lww_tie_break`, `law_tree_no_self_parent`, `law_undo_depth_nonneg`, `law_awareness_clock_monotone` |

## Replicated State

### Counters, registers, and observed-remove sets

```moonbit
test "readme_state_values" {
  let a = @mooncrdt.replica("a")
  let b = @mooncrdt.replica("b")

  let pn = @mooncrdt.pncounter()
  pn.inc(a, delta=10UL)
  pn.dec(b, delta=4UL)
  assert_eq(pn.value(), 6L)

  let older = @spec.Hlc::new(a).tick(100UL)
  let newer = @spec.Hlc::new(b).tick(200UL)
  let reg = @state.LwwRegister::new("draft", older)
  assert_eq(reg.set("final", newer).get(), "final")

  let s1 : @state.OrSet[String] = @mooncrdt.orset()
  let s2 : @state.OrSet[String] = @mooncrdt.orset()
  s1.add(a, "x")
  s1.remove("x")
  s2.add(b, "x")
  let joined = s1.merge(s2)
  assert_true(joined.contains("x"))
  assert_eq(joined.elements().length(), 1)
}
```

`MvRegister` keeps concurrent values until a newer write dominates them. `OrSet::remove` tombstones the tags observed by the local replica, so a concurrent add with a fresh tag survives.

### Causal clocks and version vectors

```moonbit
test "readme_clocks" {
  let clock = @spec.LamportClock::new()
  assert_eq(clock.tick(), 1UL)
  assert_eq(clock.observe(15UL), 16UL)

  let a = @mooncrdt.replica("a")
  let b = @mooncrdt.replica("b")
  let vv = @spec.VersionVector::new()
  ignore(vv.increment(a))
  vv.set(b, 4UL)
  let peer = @spec.VersionVector::new()
  peer.set(a, 1UL)
  assert_true(vv.merge(peer).dominates(peer))
}
```

## Documents With Delta Sync

Each document keeps a hybrid logical clock and a version vector. `delta_since` returns the operations a remote state vector has not covered, `encode_delta` packs them into LEB128 bytes, and `decode_delta` restores them.

```moonbit
test "readme_doc_delta" {
  let d1 = @mooncrdt.doc("a")
  let d2 = @mooncrdt.doc("b")
  d1.put("title", @doc.DocValue::Str("Spec"), now_ms=10UL)
  d2.put("count", @doc.DocValue::Int(42L), now_ms=12UL)

  let to_b = @doc.encode_delta(d1.delta_since(d2.state_vector()))
  let to_a = @doc.encode_delta(d2.delta_since(d1.state_vector()))
  d2.apply_delta(@doc.decode_delta(to_b[:]))
  d1.apply_delta(@doc.decode_delta(to_a[:]))

  assert_eq(d1.get("title"), Some(@doc.DocValue::Str("Spec")))
  assert_eq(d2.get("count"), Some(@doc.DocValue::Int(42L)))
  assert_eq(d1.get("count"), Some(@doc.DocValue::Int(42L)))
  assert_eq(d2.get("title"), Some(@doc.DocValue::Str("Spec")))
}
```

`DocValue` supports `Null`, `Bool`, `Int`, and `Str`. A delete is an operation with no value, ordered by the same hybrid logical clock. Malformed wire data raises `DocDecodeError::MalformedDelta(reason)` from `decode_delta`.

### Wire layout

The delta stream is a LEB128 operation count followed by that many operations:

| Field | Encoding |
|:--|:--|
| `key` | LEB128 UTF-8 length, then UTF-8 bytes |
| `replica` | LEB128 UTF-8 length, then UTF-8 bytes |
| `wall_ms`, `logical`, `seq` | Unsigned LEB128 |
| value tag | `0` absent/delete, `1` null, `2` bool plus one byte, `3` signed Int64 as LEB128 bits, `4` string with LEB128 length prefix |

## Collaborative Text

`YataText` stores character items with left and right origins. Concurrent insertions resolve deterministically, deletions become tombstones, and `delta_since` returns items in causal order so origins arrive first.

```moonbit
test "readme_text" {
  let t1 = @mooncrdt.text("alice")
  let t2 = @mooncrdt.text("bob")
  t1.insert(0, "Hi")
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  t1.insert(2, "!")
  t2.insert(2, "?")
  t1.apply_delta(t2.delta_since(t1.state_vector()))
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  assert_eq(t1.to_string(), t2.to_string())
  assert_eq(t1.to_string(), "Hi?!")
  t1.delete(0, 1)
  t2.apply_delta(t1.delta_since(t2.state_vector()))
  assert_eq(t2.to_string(), "i?!")
}
```

## Conformance

CI verifies all targets on `ubuntu-26.04`, `macos-26`, and `windows-2025`, and runs a parallel `conformance` job covering `moon prove src/laws` formal invariants, `scripts/verify_crdt_ref.py`, `moon test` conformance suite.

## License

Apache-2.0.

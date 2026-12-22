#!/usr/bin/env python3
"""Independent Python reference verification for mooncrdt join-semilattice & YATA convergence."""

from dataclasses import dataclass


def gcounter_merge(a: dict[str, int], b: dict[str, int]) -> dict[str, int]:
    keys = set(a) | set(b)
    return {k: max(a.get(k, 0), b.get(k, 0)) for k in keys}


@dataclass(frozen=True)
class YataItem:
    replica: str
    seq: int
    left: tuple[str, int] | None
    right: tuple[str, int] | None
    char: str


def yata_integrate(items: list[YataItem]) -> str:
    # Deterministic topological + YATA tie-break ordering
    by_id = {(it.replica, it.seq): it for it in items}
    order: list[tuple[str, int]] = []
    for item in sorted(items, key=lambda x: (x.seq, x.replica)):
        item_id = (item.replica, item.seq)
        if item_id in order:
            continue
        left_idx = order.index(item.left) + 1 if item.left in order else 0
        right_idx = order.index(item.right) if item.right in order else len(order)
        pos = left_idx
        while pos < right_idx:
            cur = by_id[order[pos]]
            if cur.left == item.left and cur.replica < item.replica:
                pos += 1
            else:
                break
        order.insert(pos, item_id)
    return "".join(by_id[k].char for k in order)


def lww_map_merge(
    a: dict[str, tuple[tuple[int, int, str], str | None]],
    b: dict[str, tuple[tuple[int, int, str], str | None]],
) -> dict[str, tuple[tuple[int, int, str], str | None]]:
    out = dict(a)
    for k, entry in b.items():
        if k not in out or entry[0] > out[k][0]:
            out[k] = entry
    return out


def tree_is_ancestor(parents: dict[str, str], anc: str, desc: str) -> bool:
    cur = desc
    for _ in range(len(parents) + 1):
        p = parents.get(cur)
        if p is None or p in ("__root__", "__trash__"):
            return False
        if p == anc:
            return True
        cur = p
    return False


def tree_replay(ops: list[tuple[tuple[int, int, str], str, str]]) -> dict[str, str]:
    parents: dict[str, str] = {}
    for _ts, node, target in sorted(ops, key=lambda x: x[0]):
        if target not in ("__root__", "__trash__"):
            if target == node or tree_is_ancestor(parents, node, target):
                continue
        parents[node] = target
    return parents


def digest_diff(a: dict[str, int], b: dict[str, int]) -> list[str]:
    keys = set(a) | set(b)
    return sorted(k for k in keys if a.get(k, 0) != b.get(k, 0))


def main() -> int:
    r1 = {"a": 2, "b": 1}
    r2 = {"a": 1, "b": 3, "c": 4}
    assert gcounter_merge(r1, r2) == gcounter_merge(r2, r1)
    assert sum(gcounter_merge(r1, r2).values()) == 9

    items = [
        YataItem("alice", 1, None, None, "H"),
        YataItem("alice", 2, ("alice", 1), None, "i"),
        YataItem("bob", 1, ("alice", 1), None, "!"),
    ]
    assert yata_integrate(items) == yata_integrate(list(reversed(items)))

    m1 = {"k1": ((10, 0, "a"), "v1"), "k2": ((20, 0, "a"), None)}
    m2 = {"k1": ((15, 0, "b"), "v2"), "k2": ((12, 0, "b"), "old"), "k3": ((5, 0, "b"), "v3")}
    assert lww_map_merge(m1, m2) == lww_map_merge(m2, m1)
    assert lww_map_merge(m1, m2)["k1"][1] == "v2"
    assert lww_map_merge(m1, m2)["k2"][1] is None

    # Concurrent A->B and B->A must stay acyclic in both arrival orders.
    ops = [
        ((1, 0, "a"), "A", "__root__"),
        ((1, 1, "a"), "B", "__root__"),
        ((2, 0, "a"), "A", "B"),
        ((2, 0, "b"), "B", "A"),
    ]
    p_fwd = tree_replay(ops)
    p_rev = tree_replay(list(reversed(ops)))
    assert p_fwd == p_rev
    assert p_fwd["A"] == "B" and p_fwd["B"] == "__root__"

    assert digest_diff({"a": 3, "b": 1}, {"a": 2, "b": 1, "c": 4}) == ["a", "c"]
    print("verify_crdt_ref OK: gcounter=9, yata=" + yata_integrate(items) + ", tree_acyclic=True")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

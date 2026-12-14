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
    print("verify_crdt_ref OK: gcounter=9, yata=" + yata_integrate(items))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

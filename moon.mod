name = "moonbitstack/mooncrdt"

version = "0.2.0"

readme = "README.md"

repository = "https://github.com/moonbitstack/mooncrdt"

license = "Apache-2.0"

keywords = [
  "crdt",
  "semilattice",
  "distributed",
  "local-first",
  "offline-first",
  "collaborative-editing",
  "state-vector",
  "version-vector",
  "delta-sync",
  "merkle-sync",
  "awareness",
  "leb128",
  "rle",
  "hlc",
  "gcounter",
  "pncounter",
  "lww-register",
  "lww-map",
  "or-set",
  "movable-tree",
  "undo-manager",
  "rich-text",
  "yata",
  "json",
  "text",
  "automerge",
  "yjs",
  "loro",
  "diamond-types",
]

description = "Join-semilattice CRDTs (counters, registers, OR-Set, LWW-Map, cycle-free MovableTree, DocCrdt with compact sync, YATA text with marks and UndoManager, Awareness, Merkle digest sync)."

source = "src"

import {
  "moonbitstack/moonstl@0.6.1",
  "moonbitstack/moonvar@0.3.5",
}

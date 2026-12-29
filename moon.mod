name = "moonbitstack/mooncrdt"

version = "0.3.0"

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
  "fugue",
  "eg-walker",
  "peritext",
  "riblt",
  "dot-context",
  "delta-crdt",
  "fractional-indexing",
  "columnar",
  "json",
  "text",
  "automerge",
  "yjs",
  "loro",
  "diamond-types",
]

description = "Join-semilattice CRDTs (counters, registers, OR-Set, RW-Set, LWW-Map, nested OR-Map, RGA, cycle-free MovableTree with fractional ordering, DocCrdt with MCS1 columnar snapshots, YATA/Fugue/EgWalker text with Peritext marks and UndoManager, Awareness, MerkleTree and RIBLT sync)."

source = "src"

import {
  "moonbitstack/moonstl@0.8.0",
  "moonbitstack/moonvar@0.6.0",
  "moonbitstack/moonknob@0.5.0",
}

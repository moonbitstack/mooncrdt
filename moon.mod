name = "moonbitstack/mooncrdt"

version = "0.1.0"

readme = "README.md"

repository = "https://github.com/moonbitstack/mooncrdt"

license = "Apache-2.0"

keywords = [
  "crdt",
  "distributed",
  "local-first",
  "yata",
  "automerge",
  "yjs",
  "hlc",
]

description = "Join-semilattice CRDTs (GCounter, PNCounter, LWW/MV registers, OR-Set, Automerge-style DocCrdt, Yjs-style YATA text) with state-vector delta sync."

source = "src"

import {
  "moonbitstack/moonstl@0.5.0",
  "moonbitstack/moonvar@0.3.4",
}

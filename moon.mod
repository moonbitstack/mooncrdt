name = "moonbitstack/mooncrdt"

version = "0.1.1"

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
  "leb128",
  "hlc",
  "gcounter",
  "pncounter",
  "lww-register",
  "or-set",
  "yata",
  "json",
  "text",
  "automerge",
  "yjs",
]

description = "Join-semilattice CRDTs (GCounter, PNCounter, LWW/MV registers, OR-Set, Automerge-style DocCrdt, Yjs-style YATA text) with state-vector delta sync."

source = "src"

import {
  "moonbitstack/moonstl@0.5.0",
  "moonbitstack/moonvar@0.3.4",
}

///|
/// Create a replica identifier from a short string.
pub fn replica(id : String) -> @spec.ReplicaId {
  @spec.ReplicaId::new(id)
}

///|
/// Create an empty causal dot context.
pub fn dot_context() -> @spec.DotContext {
  @spec.DotContext::new()
}

///|
/// Create an empty grow-only counter.
pub fn gcounter() -> @state.GCounter {
  @state.GCounter::new()
}

///|
/// Create an empty positive-negative counter.
pub fn pncounter() -> @state.PNCounter {
  @state.PNCounter::new()
}

///|
/// Create an empty observed-remove set.
pub fn[T : Eq + Hash] orset() -> @state.OrSet[T] {
  @state.OrSet::new()
}

///|
/// Create an empty remove-wins set.
pub fn[T : Eq + Hash] rwset() -> @state.RwSet[T] {
  @state.RwSet::new()
}

///|
/// Create an empty generic RGA sequence.
pub fn[T] rga(id : String) -> @state.Rga[T] {
  @state.Rga::new(@spec.ReplicaId::new(id))
}

///|
/// Create an empty last-writer-wins map.
pub fn[K : Eq + Hash, V] lwwmap() -> @state.LwwMap[K, V] {
  @state.LwwMap::new()
}

///|
/// Create an empty recursive observed-remove map.
pub fn[K : Eq + Hash, V] ormap() -> @state.OrMap[K, V] {
  @state.OrMap::new()
}

///|
/// Create an empty document replica.
pub fn doc(id : String) -> @doc.DocCrdt {
  @doc.DocCrdt::new(@spec.ReplicaId::new(id))
}

///|
/// Create an empty YATA collaborative text replica.
pub fn text(id : String) -> @text.YataText {
  @text.YataText::new(@spec.ReplicaId::new(id))
}

///|
/// Create an empty Fugue maximal non-interleaving text replica.
pub fn fugue(id : String) -> @text.FugueText {
  @text.FugueText::new(@spec.ReplicaId::new(id))
}

///|
/// Create an empty EuroSys 2025 Eg-walker text document.
pub fn egdoc(id : String) -> @text.EgDoc {
  @text.EgDoc::new(@spec.ReplicaId::new(id))
}

///|
/// Create an empty cycle-free movable tree replica.
pub fn tree(id : String) -> @tree.MovableTree {
  @tree.MovableTree::new(@spec.ReplicaId::new(id))
}

///|
/// Create an empty ephemeral awareness table.
pub fn awareness() -> @sync.Awareness {
  @sync.Awareness::new()
}

///|
/// Create an empty multi-level B-ary Merkle search tree.
pub fn merkle_tree(branch~ : Int32 = 4) -> @sync.MerkleTree {
  @sync.MerkleTree::new(branch~)
}

///|
/// Create an empty RIBLT encoder.
pub fn riblt_encoder() -> @sync.RibltEncoder {
  @sync.RibltEncoder::new()
}

///|
/// Create an empty RIBLT decoder.
pub fn riblt_decoder() -> @sync.RibltDecoder {
  @sync.RibltDecoder::new()
}

///|
/// Create an origin-filtered undo manager for collaborative text.
pub fn undo(origin : String) -> @text.UndoManager {
  @text.UndoManager::new(origin)
}

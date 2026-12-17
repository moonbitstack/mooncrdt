///|
/// Create a replica identifier from a short string.
pub fn replica(id : String) -> @spec.ReplicaId {
  @spec.ReplicaId::new(id)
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
/// Create an empty document replica.
pub fn doc(id : String) -> @doc.DocCrdt {
  @doc.DocCrdt::new(@spec.ReplicaId::new(id))
}

///|
/// Create an empty collaborative text replica.
pub fn text(id : String) -> @text.YataText {
  @text.YataText::new(@spec.ReplicaId::new(id))
}

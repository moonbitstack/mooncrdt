///|
pub fn replica(id : String) -> @spec.ReplicaId {
  @spec.ReplicaId::new(id)
}

///|
pub fn gcounter() -> @state.GCounter {
  @state.GCounter::new()
}

///|
pub fn pncounter() -> @state.PNCounter {
  @state.PNCounter::new()
}

///|
pub fn[T : Eq + Hash] orset() -> @state.OrSet[T] {
  @state.OrSet::new()
}

///|
pub fn doc(id : String) -> @doc.DocCrdt {
  @doc.DocCrdt::new(@spec.ReplicaId::new(id))
}

///|
pub fn text(id : String) -> @text.YataText {
  @text.YataText::new(@spec.ReplicaId::new(id))
}

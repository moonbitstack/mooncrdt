///|
/// Unique identifier of a text item: replica id plus sequence number.
#derive(Eq, Compare, Hash, Debug)
pub struct ItemId {
  replica : @spec.ReplicaId
  seq : UInt64
}

///|
/// One character item with its left and right integration origins.
#derive(Eq, Debug)
pub struct YataItem {
  id : ItemId
  origin_left : ItemId?
  origin_right : ItemId?
  text : String
  mut deleted : Bool
}

///|
/// Collaborative text sequence with YATA integration and state-vector sync.
#derive(Eq, Debug)
pub struct YataText {
  replica : @spec.ReplicaId
  vv : @spec.VersionVector
  items : Array[YataItem]
}

///|
/// Create an empty text replica.
pub fn YataText::new(replica : @spec.ReplicaId) -> YataText {
  { replica, vv: @spec.VersionVector::new(), items: [], }
}

///|
fn YataText::visible_indices(self : YataText) -> Array[Int32] {
  let out : Array[Int32] = []
  for i = 0; i < self.items.length(); i = i + 1 {
    if !self.items[i].deleted {
      out.push(i)
    }
  }
  out
}

///|
fn YataText::find_index(self : YataText, id : ItemId) -> Int32? {
  for i = 0; i < self.items.length(); i = i + 1 {
    if self.items[i].id == id {
      return Some(i)
    }
  }
  None
}

///|
/// Insert or update one item in the sequence.
pub fn YataText::integrate(self : YataText, item : YataItem) -> Unit {
  if self.find_index(item.id) is Some(existing) {
    if item.deleted {
      self.items[existing].deleted = true
    }
    return
  }
  self.vv.set(item.id.replica, item.id.seq)
  let anchor_idx = match item.origin_left {
    Some(l) =>
      match self.find_index(l) {
        Some(idx) => idx
        None => -1
      }
    None => -1
  }
  let left_pos = anchor_idx + 1
  let right_pos = match item.origin_right {
    Some(r) =>
      match self.find_index(r) {
        Some(idx) => idx
        None => self.items.length()
      }
    None => self.items.length()
  }
  let mut pos = left_pos
  while pos < right_pos {
    let cur = self.items[pos]
    if cur.origin_left == item.origin_left {
      if cur.id.replica < item.id.replica ||
        (cur.id.replica == item.id.replica && cur.id.seq < item.id.seq) {
        pos = pos + 1
      } else {
        break
      }
    } else {
      let cur_origin_idx = match cur.origin_left {
        Some(l) =>
          match self.find_index(l) {
            Some(idx) => idx
            None => -1
          }
        None => -1
      }
      if cur_origin_idx > anchor_idx {
        pos = pos + 1
      } else {
        break
      }
    }
  }
  let next_items : Array[YataItem] = []
  for i = 0; i < pos; i = i + 1 {
    next_items.push(self.items[i])
  }
  next_items.push(item)
  for i = pos; i < self.items.length(); i = i + 1 {
    next_items.push(self.items[i])
  }
  self.items.clear()
  for it in next_items {
    self.items.push(it)
  }
}

///|
/// Insert every character of `content` at visible `index`.
pub fn YataText::insert(
  self : YataText,
  index : Int32,
  content : String,
) -> Unit {
  let mut cursor = index
  for ch in content {
    let vis = self.visible_indices()
    let clamped = if cursor < 0 {
      0
    } else if cursor > vis.length() {
      vis.length()
    } else {
      cursor
    }
    let origin_left : ItemId? = if clamped == 0 {
      None
    } else {
      Some(self.items[vis[clamped - 1]].id)
    }
    let origin_right : ItemId? = if clamped >= vis.length() {
      None
    } else {
      Some(self.items[vis[clamped]].id)
    }
    let seq = self.vv.increment(self.replica)
    let item : YataItem = {
      id: { replica: self.replica, seq, },
      origin_left,
      origin_right,
      text: ch.to_string(),
      deleted: false,
    }
    self.integrate(item)
    cursor = clamped + 1
  }
}

///|
/// Mark `len` visible characters starting at `index` as deleted.
pub fn YataText::delete(self : YataText, index : Int32, len : Int32) -> Unit {
  let vis = self.visible_indices()
  if index < 0 || len <= 0 || index >= vis.length() {
    return
  }
  let end = if index + len > vis.length() { vis.length() } else { index + len }
  for i = index; i < end; i = i + 1 {
    self.items[vis[i]].deleted = true
  }
}

///|
fn has_item_id(items : Array[YataItem], id : ItemId) -> Bool {
  for item in items {
    if item.id == id {
      return true
    }
  }
  false
}

///|
/// Return items not yet covered by `remote_vv` in causal order.
pub fn YataText::delta_since(
  self : YataText,
  remote_vv : @spec.VersionVector,
) -> Array[YataItem] {
  let selected : Array[YataItem] = []
  for it in self.items {
    if it.id.seq > remote_vv.get(it.id.replica) || it.deleted {
      selected.push(it)
    }
  }
  // Integration is only defined once an item's origins exist, so emit selected
  // items in causal order rather than internal array order.
  let out : Array[YataItem] = []
  let emitted : Array[YataItem] = []
  let mut progressed = true
  while out.length() < selected.length() && progressed {
    progressed = false
    for it in selected {
      if has_item_id(emitted, it.id) {
        continue
      }
      let left_ready = match it.origin_left {
        Some(l) => !has_item_id(selected, l) || has_item_id(emitted, l)
        None => true
      }
      let right_ready = match it.origin_right {
        Some(r) => !has_item_id(selected, r) || has_item_id(emitted, r)
        None => true
      }
      if left_ready && right_ready {
        out.push(it)
        emitted.push(it)
        progressed = true
      }
    }
  }
  for it in selected {
    if !has_item_id(emitted, it.id) {
      out.push(it)
    }
  }
  out
}

///|
/// Apply a decoded delta of items.
pub fn YataText::apply_delta(self : YataText, delta : Array[YataItem]) -> Unit {
  for it in delta {
    self.integrate(it)
  }
}

///|
/// Merge all items from another text replica.
pub fn YataText::merge(self : YataText, other : YataText) -> Unit {
  self.apply_delta(other.items)
}

///|
/// Return the version vector of integrated items.
pub fn YataText::state_vector(self : YataText) -> @spec.VersionVector {
  self.vv
}

///|
/// Render the visible text without deleted items.
pub fn YataText::to_string(self : YataText) -> String {
  let buf = StringBuilder()
  for it in self.items {
    if !it.deleted {
      buf.write_string(it.text)
    }
  }
  buf.to_string()
}

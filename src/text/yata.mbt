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
/// Sticky cursor position anchored to a stable item identifier rather than a raw offset.
#derive(Eq, Debug)
pub struct RelPos {
  item : ItemId?
  bias : AnchorBias
}

///|
/// Collaborative text sequence with YATA integration, chunked visible-count index,
/// sticky relative positions, Peritext marks, and state-vector sync.
#derive(Eq, Debug)
pub struct YataText {
  replica : @spec.ReplicaId
  vv : @spec.VersionVector
  items : Array[YataItem]
  marks : Array[TextMark]
  // Chunked visible-count prefix blocks (block size = 64) for fast offset seeking.
  blocks : Array[Int32]
}

///|
const YATA_BLOCK_SIZE : Int32 = 64

///|
/// Create an empty text replica.
pub fn YataText::new(replica : @spec.ReplicaId) -> YataText {
  { replica, vv: @spec.VersionVector::new(), items: [], marks: [], blocks: [], }
}

///|
fn YataText::rebuild_blocks(self : YataText) -> Unit {
  self.blocks.clear()
  let n = self.items.length()
  let mut i = 0
  while i < n {
    let end = if i + YATA_BLOCK_SIZE < n { i + YATA_BLOCK_SIZE } else { n }
    let mut count = 0
    for j = i; j < end; j = j + 1 {
      if !self.items[j].deleted {
        count = count + 1
      }
    }
    self.blocks.push(count)
    i = end
  }
}

///|
/// Return the total count of visible (non-deleted) characters.
pub fn YataText::visible_len(self : YataText) -> Int32 {
  let mut total = 0
  for b in self.blocks {
    total = total + b
  }
  total
}

///|
fn YataText::visible_pos(self : YataText, vis_index : Int32) -> Int32? {
  if vis_index < 0 {
    return None
  }
  let mut rem = vis_index
  let mut base = 0
  for b = 0; b < self.blocks.length(); b = b + 1 {
    let count = self.blocks[b]
    if rem < count {
      let end = if base + YATA_BLOCK_SIZE < self.items.length() {
        base + YATA_BLOCK_SIZE
      } else {
        self.items.length()
      }
      for j = base; j < end; j = j + 1 {
        if !self.items[j].deleted {
          if rem == 0 {
            return Some(j)
          }
          rem = rem - 1
        }
      }
    }
    rem = rem - count
    base = base + YATA_BLOCK_SIZE
  }
  None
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
    if item.deleted && !self.items[existing].deleted {
      self.items[existing].deleted = true
      let bi = existing / YATA_BLOCK_SIZE
      if bi >= 0 && bi < self.blocks.length() {
        self.blocks[bi] = self.blocks[bi] - 1
      }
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
  self.rebuild_blocks()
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
    let vlen = self.visible_len()
    let clamped = if cursor < 0 {
      0
    } else if cursor > vlen {
      vlen
    } else {
      cursor
    }
    let origin_left : ItemId? = if clamped == 0 {
      None
    } else {
      match self.visible_pos(clamped - 1) {
        Some(idx) => Some(self.items[idx].id)
        None => None
      }
    }
    let origin_right : ItemId? = if clamped >= vlen {
      None
    } else {
      match self.visible_pos(clamped) {
        Some(idx) => Some(self.items[idx].id)
        None => None
      }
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
    let idx = vis[i]
    if !self.items[idx].deleted {
      self.items[idx].deleted = true
      let bi = idx / YATA_BLOCK_SIZE
      if bi >= 0 && bi < self.blocks.length() {
        self.blocks[bi] = self.blocks[bi] - 1
      }
    }
  }
}

///|
/// Capture a sticky relative cursor anchored at visible `index`.
pub fn YataText::rel_pos_at(
  self : YataText,
  index : Int32,
  bias~ : AnchorBias = AnchorBias::Before,
) -> RelPos {
  let vlen = self.visible_len()
  if vlen == 0 || index <= 0 {
    if bias == AnchorBias::Before && vlen > 0 {
      match self.visible_pos(0) {
        Some(idx) => return { item: Some(self.items[idx].id), bias, }
        None => ()
      }
    }
    return { item: None, bias, }
  }
  if index >= vlen {
    match self.visible_pos(vlen - 1) {
      Some(idx) =>
        return { item: Some(self.items[idx].id), bias: AnchorBias::After, }
      None => return { item: None, bias, }
    }
  }
  match self.visible_pos(index) {
    Some(idx) => { item: Some(self.items[idx].id), bias, }
    None => { item: None, bias, }
  }
}

///|
/// Resolve a sticky relative cursor back to its current visible character offset.
pub fn YataText::resolve_rel_pos(self : YataText, pos : RelPos) -> Int32 {
  match pos.item {
    None =>
      match pos.bias {
        AnchorBias::Before => 0
        AnchorBias::After => self.visible_len()
      }
    Some(id) =>
      match self.find_index(id) {
        None => 0
        Some(target_idx) => {
          let mut vis_before = 0
          for i = 0; i < target_idx; i = i + 1 {
            if !self.items[i].deleted {
              vis_before = vis_before + 1
            }
          }
          match pos.bias {
            AnchorBias::Before => vis_before
            AnchorBias::After =>
              if self.items[target_idx].deleted {
                vis_before
              } else {
                vis_before + 1
              }
          }
        }
      }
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
/// Merge all items and marks from another text replica.
pub fn YataText::merge(self : YataText, other : YataText) -> Unit {
  self.apply_delta(other.items)
  for m in other.marks {
    self.integrate_mark(m)
  }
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

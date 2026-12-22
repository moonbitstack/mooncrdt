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
/// Rich-text attribute mark anchored to start and end item identifiers.
#derive(Eq, Debug)
pub struct TextMark {
  id : ItemId
  start : ItemId
  end : ItemId
  attr : String
  value : String
}

///|
/// Errors raised when decoding a run-length encoded text update fails.
#derive(Eq, Debug)
pub suberror TextDecodeError {
  MalformedUpdate(String)
}

///|
/// Collaborative text sequence with YATA integration, marks, and state-vector sync.
#derive(Eq, Debug)
pub struct YataText {
  replica : @spec.ReplicaId
  vv : @spec.VersionVector
  items : Array[YataItem]
  marks : Array[TextMark]
}

///|
/// Create an empty text replica.
pub fn YataText::new(replica : @spec.ReplicaId) -> YataText {
  { replica, vv: @spec.VersionVector::new(), items: [], marks: [], }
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
/// Merge all items and marks from another text replica.
pub fn YataText::merge(self : YataText, other : YataText) -> Unit {
  self.apply_delta(other.items)
  for m in other.marks {
    self.integrate_mark(m)
  }
}

///|
/// Anchor an attribute mark across `len` visible characters starting at `index`.
pub fn YataText::format(
  self : YataText,
  index : Int32,
  len : Int32,
  attr : String,
  value : String,
) -> TextMark? {
  let vis = self.visible_indices()
  if index < 0 || len <= 0 || index >= vis.length() {
    return None
  }
  let end_vis = if index + len > vis.length() {
    vis.length() - 1
  } else {
    index + len - 1
  }
  let start = self.items[vis[index]].id
  let end = self.items[vis[end_vis]].id
  let seq = self.vv.increment(self.replica)
  let mark : TextMark = {
    id: { replica: self.replica, seq, },
    start,
    end,
    attr,
    value,
  }
  self.integrate_mark(mark)
  Some(mark)
}

///|
/// Insert a formatting mark idempotently ordered by mark identifier.
pub fn YataText::integrate_mark(self : YataText, mark : TextMark) -> Unit {
  for existing in self.marks {
    if existing.id == mark.id {
      return
    }
  }
  self.vv.set(mark.id.replica, mark.id.seq)
  self.marks.push(mark)
  self.marks.sort_by(fn(a, b) { Compare::compare(a.id, b.id) })
}

///|
/// Return active attribute marks covering the visible character at `visible_index`.
pub fn YataText::marks_at(
  self : YataText,
  visible_index : Int32,
) -> Array[(String, String)] {
  let vis = self.visible_indices()
  if visible_index < 0 || visible_index >= vis.length() {
    return []
  }
  let target_pos = vis[visible_index]
  let latest : Map[String, (ItemId, String)] = Map([])
  for m in self.marks {
    match (self.find_index(m.start), self.find_index(m.end)) {
      (Some(s), Some(e)) => {
        let lo = if s <= e { s } else { e }
        let hi = if s <= e { e } else { s }
        if target_pos >= lo && target_pos <= hi {
          match latest.get(m.attr) {
            Some((cur_id, _)) =>
              if m.id > cur_id {
                latest[m.attr] = (m.id, m.value)
              }
            None => latest[m.attr] = (m.id, m.value)
          }
        }
      }
      _ => ()
    }
  }
  let out : Array[(String, String)] = []
  for attr, pair in latest {
    out.push((attr, pair.1))
  }
  out.sort_by(fn(a, b) { a.0.compare(b.0) })
  out
}

///|
fn write_text_str(buf : Buffer, s : String) -> Unit {
  let bytes = @utf8.encode(s)
  @leb128.write(buf, bytes.length().to_uint64())
  buf.write_bytesview(bytes[:])
}

///|
fn read_text_str(
  bs : BytesView,
  at : Int32,
) -> (String, Int32) raise TextDecodeError {
  let (len_u, used) = @leb128.decode(bs, at~) catch {
    _ => raise MalformedUpdate("bad string length")
  }
  let next = at + used
  let len = len_u.to_int()
  if len < 0 || next + len > bs.length() {
    raise MalformedUpdate("string out of bounds")
  }
  let s = @utf8.decode(bs[next:next + len]) catch {
    _ => raise MalformedUpdate("invalid utf8")
  }
  (s, next + len)
}

///|
fn intern_replica(
  table : Array[String],
  index : Map[String, Int32],
  rep : String,
) -> Int32 {
  match index.get(rep) {
    Some(i) => i
    None => {
      let i = table.length()
      table.push(rep)
      index[rep] = i
      i
    }
  }
}

///|
fn write_opt_item_id(
  buf : Buffer,
  id : ItemId?,
  index : Map[String, Int32],
) -> Unit {
  match id {
    None => buf.write_byte(b'\x00')
    Some(v) => {
      buf.write_byte(b'\x01')
      @leb128.write(buf, index.get(v.replica.as_str()).unwrap_or(0).to_uint64())
      @leb128.write(buf, v.seq)
    }
  }
}

///|
fn read_opt_item_id(
  bs : BytesView,
  at : Int32,
  table : Array[String],
) -> (ItemId?, Int32) raise TextDecodeError {
  if at >= bs.length() {
    raise MalformedUpdate("missing origin tag")
  }
  let tag = bs[at]
  if tag == b'\x00' {
    return (None, at + 1)
  }
  if tag != b'\x01' {
    raise MalformedUpdate("unknown origin tag")
  }
  let (rep_u, u1) = @leb128.decode(bs, at=at + 1) catch {
    _ => raise MalformedUpdate("bad origin replica index")
  }
  let rep_idx = rep_u.to_int()
  if rep_idx < 0 || rep_idx >= table.length() {
    raise MalformedUpdate("origin replica out of range")
  }
  let (seq, u2) = @leb128.decode(bs, at=at + 1 + u1) catch {
    _ => raise MalformedUpdate("bad origin seq")
  }
  (
    Some({ replica: @spec.ReplicaId::new(table[rep_idx]), seq, }),
    at + 1 + u1 + u2,
  )
}

///|
/// Encode text items into a compact run-length compressed binary update (`MYU1`).
pub fn encode_update(items : Array[YataItem]) -> Bytes {
  let table : Array[String] = []
  let index : Map[String, Int32] = Map([])
  for it in items {
    ignore(intern_replica(table, index, it.id.replica.as_str()))
    match it.origin_left {
      Some(l) => ignore(intern_replica(table, index, l.replica.as_str()))
      None => ()
    }
    match it.origin_right {
      Some(r) => ignore(intern_replica(table, index, r.replica.as_str()))
      None => ()
    }
  }
  let runs : Array[(ItemId, ItemId?, ItemId?, Bool, String)] = []
  let mut i = 0
  while i < items.length() {
    let head = items[i]
    let buf = StringBuilder()
    buf.write_string(head.text)
    let mut prev_seq = head.id.seq
    let mut j = i + 1
    while j < items.length() {
      let cur = items[j]
      let expected_left : ItemId? = Some({
        replica: head.id.replica,
        seq: prev_seq,
      })
      if cur.id.replica == head.id.replica &&
        cur.id.seq == prev_seq + 1UL &&
        cur.origin_left == expected_left &&
        cur.origin_right == head.origin_right &&
        cur.deleted == head.deleted {
        buf.write_string(cur.text)
        prev_seq = cur.id.seq
        j = j + 1
      } else {
        break
      }
    }
    runs.push(
      (
        head.id,
        head.origin_left,
        head.origin_right,
        head.deleted,
        buf.to_string(),
      ),
    )
    i = j
  }
  let out = Buffer()
  out.write_bytesview(b"MYU1"[:])
  @leb128.write(out, table.length().to_uint64())
  for rep in table {
    write_text_str(out, rep)
  }
  @leb128.write(out, runs.length().to_uint64())
  for run in runs {
    let (id, left, right, deleted, chunk) = run
    @leb128.write(out, index.get(id.replica.as_str()).unwrap_or(0).to_uint64())
    @leb128.write(out, id.seq)
    write_opt_item_id(out, left, index)
    write_opt_item_id(out, right, index)
    out.write_byte(if deleted { b'\x01' } else { b'\x00' })
    write_text_str(out, chunk)
  }
  out.to_bytes()
}

///|
/// Decode a run-length compressed binary text update (`MYU1`) back into items.
pub fn decode_update(bs : BytesView) -> Array[YataItem] raise TextDecodeError {
  if bs.length() < 4 ||
    bs[0] != b'M' ||
    bs[1] != b'Y' ||
    bs[2] != b'U' ||
    bs[3] != b'1' {
    raise MalformedUpdate("bad magic header")
  }
  let (tab_len_u, u0) = @leb128.decode(bs, at=4) catch {
    _ => raise MalformedUpdate("bad replica table count")
  }
  let mut pos = 4 + u0
  let tab_len = tab_len_u.to_int()
  let table : Array[String] = []
  for _i = 0; _i < tab_len; _i = _i + 1 {
    let (rep, next_p) = read_text_str(bs, pos)
    table.push(rep)
    pos = next_p
  }
  let (run_count_u, u1) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedUpdate("bad run count")
  }
  pos = pos + u1
  let run_count = run_count_u.to_int()
  let out : Array[YataItem] = []
  for _r = 0; _r < run_count; _r = _r + 1 {
    let (rep_u, ur) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedUpdate("bad run replica index")
    }
    pos = pos + ur
    let rep_idx = rep_u.to_int()
    if rep_idx < 0 || rep_idx >= table.length() {
      raise MalformedUpdate("run replica out of range")
    }
    let rep = @spec.ReplicaId::new(table[rep_idx])
    let (start_seq, us) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedUpdate("bad run seq")
    }
    pos = pos + us
    let (origin_left, pl) = read_opt_item_id(bs, pos, table)
    let (origin_right, pr) = read_opt_item_id(bs, pl, table)
    if pr >= bs.length() {
      raise MalformedUpdate("missing deleted flag")
    }
    let deleted = bs[pr] != b'\x00'
    let (chunk, pc) = read_text_str(bs, pr + 1)
    pos = pc
    let mut seq = start_seq
    let mut cur_left = origin_left
    for ch in chunk {
      let id : ItemId = { replica: rep, seq, }
      out.push({
        id,
        origin_left: cur_left,
        origin_right,
        text: ch.to_string(),
        deleted,
      })
      cur_left = Some(id)
      seq = seq + 1UL
    }
  }
  out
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

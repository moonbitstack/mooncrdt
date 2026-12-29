///|
/// Peritext boundary anchor bias controlling whether text inserted at a mark
/// boundary expands inside (`Before` on start, `After` on end) or stays outside.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum AnchorBias {
  Before
  After
}

///|
/// Rich-text attribute mark anchored to start and end item identifiers with
/// Peritext boundary bias and optional removal flag.
#derive(Eq, Debug)
pub struct TextMark {
  id : ItemId
  start : ItemId
  end : ItemId
  attr : String
  value : String
  start_bias : AnchorBias
  end_bias : AnchorBias
  removed : Bool
}

///|
/// Contiguous rendered text span carrying the active attribute set.
#derive(Eq, Debug)
pub struct RichSpan {
  start : Int32
  end : Int32
  text : String
  attrs : Array[(String, String)]
}

///|
/// Anchor an attribute mark across `len` visible characters starting at `index`
/// using default inclusive boundary bias.
pub fn YataText::format(
  self : YataText,
  index : Int32,
  len : Int32,
  attr : String,
  value : String,
) -> TextMark? {
  self.format_biased(
    index,
    len,
    attr,
    value,
    start_bias=AnchorBias::Before,
    end_bias=AnchorBias::After,
  )
}

///|
/// Anchor a Peritext attribute mark with explicit start/end expansion biases.
/// For bold use `(After, After)` or `(Before, After)`; for links use `(After, Before)`.
pub fn YataText::format_biased(
  self : YataText,
  index : Int32,
  len : Int32,
  attr : String,
  value : String,
  start_bias~ : AnchorBias = AnchorBias::Before,
  end_bias~ : AnchorBias = AnchorBias::After,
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
    start_bias,
    end_bias,
    removed: false,
  }
  self.integrate_mark(mark)
  Some(mark)
}

///|
/// Emit a Peritext remove mark erasing `attr` across `len` visible characters.
pub fn YataText::unformat(
  self : YataText,
  index : Int32,
  len : Int32,
  attr : String,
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
    value: "",
    start_bias: AnchorBias::Before,
    end_bias: AnchorBias::After,
    removed: true,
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
fn mark_covers_pos(
  m : TextMark,
  target_pos : Int32,
  start_idx : Int32,
  end_idx : Int32,
  target_id : ItemId,
  item_is_newer_than_mark : Bool,
) -> Bool {
  let lo = if start_idx <= end_idx { start_idx } else { end_idx }
  let hi = if start_idx <= end_idx { end_idx } else { start_idx }
  if target_pos < lo || target_pos > hi {
    // Check expansion for items inserted strictly after the mark's anchor end/start.
    if target_pos > hi &&
      m.end_bias == AnchorBias::After &&
      item_is_newer_than_mark {
      // Only expand when this item was inserted immediately adjacent (no gap of older items).
      let _ = target_id
      return target_pos == hi + 1
    }
    if target_pos < lo &&
      m.start_bias == AnchorBias::Before &&
      item_is_newer_than_mark {
      return target_pos == lo - 1
    }
    return false
  }
  true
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
  let target_item = self.items[target_pos]
  let latest : Map[String, (ItemId, String, Bool)] = Map([])
  for m in self.marks {
    match (self.find_index(m.start), self.find_index(m.end)) {
      (Some(s), Some(e)) => {
        let newer = target_item.id.seq > m.id.seq
        if mark_covers_pos(m, target_pos, s, e, target_item.id, newer) {
          match latest.get(m.attr) {
            Some((cur_id, _, _)) =>
              if m.id > cur_id {
                latest[m.attr] = (m.id, m.value, m.removed)
              }
            None => latest[m.attr] = (m.id, m.value, m.removed)
          }
        }
      }
      _ => ()
    }
  }
  let out : Array[(String, String)] = []
  for attr, triple in latest {
    if !triple.2 {
      out.push((attr, triple.1))
    }
  }
  out.sort_by(fn(a, b) { a.0.compare(b.0) })
  out
}

///|
/// Partition visible text into contiguous styled spans ready for rich-text rendering.
pub fn YataText::rich_spans(self : YataText) -> Array[RichSpan] {
  let vis = self.visible_indices()
  if vis.length() == 0 {
    return []
  }
  let spans : Array[RichSpan] = []
  let mut cur_start = 0
  let mut cur_attrs = self.marks_at(0)
  let buf = StringBuilder()
  buf.write_string(self.items[vis[0]].text)
  for i = 1; i < vis.length(); i = i + 1 {
    let attrs = self.marks_at(i)
    if attrs == cur_attrs {
      buf.write_string(self.items[vis[i]].text)
    } else {
      spans.push({
        start: cur_start,
        end: i,
        text: buf.to_string(),
        attrs: cur_attrs,
      })
      buf.reset()
      buf.write_string(self.items[vis[i]].text)
      cur_start = i
      cur_attrs = attrs
    }
  }
  spans.push({
    start: cur_start,
    end: vis.length(),
    text: buf.to_string(),
    attrs: cur_attrs,
  })
  spans
}

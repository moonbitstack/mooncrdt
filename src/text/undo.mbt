///|
/// One reversible character change captured by an undo manager.
#derive(Eq, Debug)
pub(all) enum TextChange {
  Insert(ItemId, String)
  Delete(ItemId, String)
}

///|
/// One grouped transaction entry on an undo or redo stack.
#derive(Eq, Debug)
pub struct UndoEntry {
  origin : String
  changes : Array[TextChange]
}

///|
/// Origin-filtered undo and redo manager for collaborative text replicas.
#derive(Eq, Debug)
pub struct UndoManager {
  origin : String
  undo_stack : Array[UndoEntry]
  redo_stack : Array[UndoEntry]
}

///|
/// Create an undo manager tracking only edits matching `origin`.
pub fn UndoManager::new(origin : String) -> UndoManager {
  { origin, undo_stack: [], redo_stack: [], }
}

///|
/// Insert `content` at visible `index`, recording an undo entry only for local origin.
pub fn UndoManager::insert(
  self : UndoManager,
  text : YataText,
  index : Int32,
  content : String,
  origin~ : String = "",
) -> Unit {
  let eff_origin = if origin == "" { self.origin } else { origin }
  let before : Map[ItemId, Bool] = Map([])
  for it in text.items {
    before[it.id] = true
  }
  text.insert(index, content)
  if eff_origin != self.origin {
    return
  }
  let changes : Array[TextChange] = []
  for it in text.items {
    if !before.get(it.id).unwrap_or(false) {
      changes.push(TextChange::Insert(it.id, it.text))
    }
  }
  if changes.length() > 0 {
    self.undo_stack.push({ origin: eff_origin, changes, })
    self.redo_stack.clear()
  }
}

///|
/// Delete `len` visible characters at `index`, recording an undo entry only for local origin.
pub fn UndoManager::delete(
  self : UndoManager,
  text : YataText,
  index : Int32,
  len : Int32,
  origin~ : String = "",
) -> Unit {
  let eff_origin = if origin == "" { self.origin } else { origin }
  let vis = text.visible_indices()
  if index < 0 || len <= 0 || index >= vis.length() {
    return
  }
  let end = if index + len > vis.length() { vis.length() } else { index + len }
  let changes : Array[TextChange] = []
  for i = index; i < end; i = i + 1 {
    let it = text.items[vis[i]]
    changes.push(TextChange::Delete(it.id, it.text))
  }
  text.delete(index, len)
  if eff_origin != self.origin {
    return
  }
  if changes.length() > 0 {
    self.undo_stack.push({ origin: eff_origin, changes, })
    self.redo_stack.clear()
  }
}

///|
/// Apply a remote delta without pushing it onto the local undo stack.
pub fn UndoManager::record_remote(
  _self : UndoManager,
  text : YataText,
  delta : Array[YataItem],
) -> Unit {
  text.apply_delta(delta)
}

///|
fn apply_inverse(text : YataText, entry : UndoEntry) -> UndoEntry {
  let inverse : Array[TextChange] = []
  let mut i = entry.changes.length() - 1
  while i >= 0 {
    match entry.changes[i] {
      TextChange::Insert(id, ch) =>
        match text.find_index(id) {
          Some(idx) => {
            text.items[idx].deleted = true
            inverse.push(TextChange::Delete(id, ch))
          }
          None => ()
        }
      TextChange::Delete(id, ch) => {
        let origin_left : ItemId? = Some(id)
        let origin_right : ItemId? = match text.find_index(id) {
          Some(idx) =>
            if idx + 1 < text.items.length() {
              Some(text.items[idx + 1].id)
            } else {
              None
            }
          None => None
        }
        let seq = text.vv.increment(text.replica)
        let new_id : ItemId = { replica: text.replica, seq, }
        let item : YataItem = {
          id: new_id,
          origin_left,
          origin_right,
          text: ch,
          deleted: false,
        }
        text.integrate(item)
        inverse.push(TextChange::Insert(new_id, ch))
      }
    }
    i = i - 1
  }
  { origin: entry.origin, changes: inverse, }
}

///|
/// Revert the most recent local edit while leaving remote collaborator edits intact.
pub fn UndoManager::undo(self : UndoManager, text : YataText) -> Bool {
  match self.undo_stack.pop() {
    Some(entry) => {
      let redo_entry = apply_inverse(text, entry)
      if redo_entry.changes.length() > 0 {
        self.redo_stack.push(redo_entry)
      }
      true
    }
    None => false
  }
}

///|
/// Reapply the most recently undone local edit.
pub fn UndoManager::redo(self : UndoManager, text : YataText) -> Bool {
  match self.redo_stack.pop() {
    Some(entry) => {
      let undo_entry = apply_inverse(text, entry)
      if undo_entry.changes.length() > 0 {
        self.undo_stack.push(undo_entry)
      }
      true
    }
    None => false
  }
}

///|
/// Return true when at least one local edit can be undone.
pub fn UndoManager::can_undo(self : UndoManager) -> Bool {
  self.undo_stack.length() > 0
}

///|
/// Return true when at least one undone edit can be redone.
pub fn UndoManager::can_redo(self : UndoManager) -> Bool {
  self.redo_stack.length() > 0
}

///|
/// Return the number of entries currently on the undo stack.
pub fn UndoManager::undo_depth(self : UndoManager) -> Int32 {
  self.undo_stack.length()
}

///|
/// Return the number of entries currently on the redo stack.
pub fn UndoManager::redo_depth(self : UndoManager) -> Int32 {
  self.redo_stack.length()
}

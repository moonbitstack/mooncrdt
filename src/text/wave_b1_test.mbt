///|
test "undo_manager_ignores_remote_edits" {
  let local_text = @text.YataText::new(@spec.ReplicaId::new("alice"))
  let remote_text = @text.YataText::new(@spec.ReplicaId::new("bob"))
  let mgr = @text.UndoManager::new("alice")
  mgr.insert(local_text, 0, "hello")
  remote_text.apply_delta(local_text.delta_since(remote_text.state_vector()))
  // Remote collaborator inserts text at the end.
  remote_text.insert(5, " world")
  mgr.record_remote(
    local_text,
    remote_text.delta_since(local_text.state_vector()),
  )
  assert_eq(local_text.to_string(), "hello world")
  assert_eq(mgr.undo_depth(), 1)
  // An explicit non-local origin insert is also excluded from local undo.
  mgr.insert(local_text, 11, "!", origin="bob")
  assert_eq(local_text.to_string(), "hello world!")
  assert_eq(mgr.undo_depth(), 1)
  // Undo removes only alice's "hello", keeping bob's " world!".
  assert_true(mgr.undo(local_text))
  assert_eq(local_text.to_string(), " world!")
  assert_false(mgr.can_undo())
  assert_true(mgr.can_redo())
  // Redo restores "hello".
  assert_true(mgr.redo(local_text))
  assert_eq(local_text.to_string(), "hello world!")
  assert_eq(mgr.redo_depth(), 0)
}

///|
test "undo_manager_reverses_local_delete" {
  let t = @text.YataText::new(@spec.ReplicaId::new("alice"))
  let mgr = @text.UndoManager::new("alice")
  mgr.insert(t, 0, "abcdef")
  mgr.delete(t, 2, 2)
  assert_eq(t.to_string(), "abef")
  assert_true(mgr.undo(t))
  assert_eq(t.to_string(), "abcdef")
  assert_true(mgr.redo(t))
  assert_eq(t.to_string(), "abef")
}

///|
test "text_marks_stay_anchored_across_concurrent_inserts" {
  let t1 = @text.YataText::new(@spec.ReplicaId::new("alice"))
  let t2 = @text.YataText::new(@spec.ReplicaId::new("bob"))
  t1.insert(0, "hello world")
  ignore(t1.format(6, 5, "bold", "true"))
  t2.merge(t1)
  // Insert prefix on remote replica; mark stays on "world".
  t2.insert(0, ">> ")
  assert_eq(t2.marks_at(0), [])
  assert_eq(t2.marks_at(9), [("bold", "true")])
  assert_eq(t2.marks_at(13), [("bold", "true")])
  assert_eq(t2.marks_at(8), [])
}

///|
test "text_rle_update_roundtrips_and_compacts" {
  let t = @text.YataText::new(@spec.ReplicaId::new("alice"))
  t.insert(0, "aaaaaaaaaaaaaaaaaaaa")
  let delta = t.delta_since(@spec.VersionVector::new())
  let wire = @text.encode_update(delta)
  // RLE packs 20 contiguous characters into a single run far smaller than 20 raw records.
  assert_true(wire.length() < 60)
  let back = @text.decode_update(wire[:]) catch { _ => panic() }
  assert_eq(back, delta)
  let peer = @text.YataText::new(@spec.ReplicaId::new("bob"))
  peer.apply_delta(back)
  assert_eq(peer.to_string(), "aaaaaaaaaaaaaaaaaaaa")
  let bad = match (Ok(@text.decode_update(b"NOPE"[:])) catch { e => Err(e) }) {
    Ok(_) => false
    Err(@text.MalformedUpdate(_)) | Err(@text.LimitExceeded(_)) => true
  }
  assert_true(bad)
}

///|
test "merkle_tree_multi_level_diff" {
  let t1 = @sync.MerkleTree::new(branch=3)
  let t2 = @sync.MerkleTree::new(branch=3)
  for i = 0; i < 12; i = i + 1 {
    let k = "k" + i.to_string()
    t1.insert(k, i.to_uint64())
    t2.insert(k, i.to_uint64())
  }
  assert_eq(t1.root_hash(), t2.root_hash())
  assert_eq(t1.diff_keys(t2), [])
  t2.insert("k5", 999UL)
  t2.insert("k99", 1UL)
  assert_eq(t1.diff_keys(t2), ["k5", "k99"])
}

///|
test "riblt_and_sync_session_recover_symmetric_diff" {
  let local_keys : Array[UInt64] = []
  let remote_keys : Array[UInt64] = []
  for i = 1; i <= 50; i = i + 1 {
    local_keys.push(i.to_uint64())
    remote_keys.push(i.to_uint64())
  }
  remote_keys.push(101UL)
  remote_keys.push(102UL)
  local_keys.push(201UL)

  let s_local = @sync.SyncSession::new(local_keys, batch_size=6)
  let s_remote = @sync.SyncSession::new(remote_keys, batch_size=6)
  let mut converged = false
  for _round = 0; _round < 10; _round = _round + 1 {
    if s_local.receive_symbols(s_remote.next_symbols()) {
      converged = true
      break
    }
  }
  assert_true(converged)
  assert_true(s_local.is_synced())
  assert_eq(s_local.remote_missing(), [101UL, 102UL])
  assert_eq(s_local.local_missing(), [201UL])
}

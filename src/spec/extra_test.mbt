///|
test "dot_context_compacts_contiguous_and_collapses_gaps" {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let ctx = @spec.DotContext::new()
  // Out-of-order dots create a discrete cloud entry until the gap is filled.
  ctx.add(@spec.Dot::new(a, 1UL))
  ctx.add(@spec.Dot::new(a, 3UL))
  assert_true(ctx.has(@spec.Dot::new(a, 1UL)))
  assert_false(ctx.has(@spec.Dot::new(a, 2UL)))
  assert_true(ctx.has(@spec.Dot::new(a, 3UL)))
  assert_eq(ctx.cloud_len(), 1)
  ctx.add(@spec.Dot::new(a, 2UL))
  assert_eq(ctx.cloud_len(), 0)
  assert_eq(ctx.max_seq(a), 3UL)
  // Sequential writes keep the cloud empty.
  for _i = 0; _i < 200; _i = _i + 1 {
    let _ = ctx.next_dot(b)
  }
  assert_eq(ctx.cloud_len(), 0)
  assert_eq(ctx.to_vv().get(b), 200UL)
  let other = @spec.DotContext::new()
  other.add(@spec.Dot::new(a, 4UL))
  let joined = ctx.merge(other)
  assert_eq(joined.cloud_len(), 0)
  assert_eq(joined.max_seq(a), 4UL)
  assert_eq(joined.max_seq(b), 200UL)
}

///|
test "moonknob_resolve_precedence_and_error_limits" {
  let preset = @spec.DecodeLimits::strict()
  let cfg : @spec.DecodeLimits = {
    max_bytes: 2048,
    max_ops: 100,
    max_rle_run: 64,
    max_depth: 8,
  }
  let resolved = @spec.DecodeLimits::resolve(
    preset~,
    config=cfg,
    max_rle_run=16,
  )
  assert_eq(resolved.max_bytes, 2048)
  assert_eq(resolved.max_ops, 100)
  assert_eq(resolved.max_rle_run, 16)
  assert_eq(resolved.max_depth, 8)
  let cp = @spec.CompactPolicy::resolve(min_tombstones=10)
  assert_eq(cp.min_tombstones, 10)
  let sc = @spec.SyncConfig::resolve(fanout=8)
  assert_eq(sc.fanout, 8)

  let over = match (Ok(resolved.check_rle_run(17)) catch { e => Err(e) }) {
    Ok(_) => false
    Err(e) => e.error_class() == @spec.ErrorClass::ResourceExhausted
  }
  assert_true(over)
  let neg = match (Ok(resolved.check_rle_run(-1)) catch { e => Err(e) }) {
    Ok(_) => false
    Err(e) => e.error_class() == @spec.ErrorClass::Permanent
  }
  assert_true(neg)
  let rem = @spec.DecodeLimits::consume_ops(10, 4) catch { _ => -1 }
  assert_eq(rem, 6)
  let blew = match
    (Ok(@spec.DecodeLimits::consume_ops(3, 5)) catch { e => Err(e) }) {
    Ok(_) => false
    Err(@spec.CrdtError::Exceeded(_)) => true
    Err(_) => false
  }
  assert_true(blew)
}

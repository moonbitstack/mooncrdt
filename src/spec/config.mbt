///|
/// Error classification compatible with resilience layers without pulling async deps.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum ErrorClass {
  Permanent
  ResourceExhausted
}

///|
/// Unified error type for CRDT decoding and quota enforcement.
#derive(Eq, Debug)
pub(all) suberror CrdtError {
  Refused(String)
  Exceeded(String)
}

///|
/// Classify a `CrdtError` into permanent refusal or resource exhaustion.
pub fn CrdtError::error_class(self : CrdtError) -> ErrorClass {
  match self {
    Refused(_) => ErrorClass::Permanent
    Exceeded(_) => ErrorClass::ResourceExhausted
  }
}

///|
/// Streaming decode budget protecting against malformed or RLE-bomb payloads.
#derive(Eq, Debug)
pub(all) struct DecodeLimits {
  max_bytes : Int32
  max_ops : Int32
  max_rle_run : Int32
  max_depth : Int32
}

///|
/// Default safe decode limits for local-first document and text updates.
pub fn DecodeLimits::default() -> DecodeLimits {
  {
    max_bytes: 16 * 1024 * 1024,
    max_ops: 250000,
    max_rle_run: 65536,
    max_depth: 32,
  }
}

///|
/// Strict decode limits suitable for untrusted network peers.
pub fn DecodeLimits::strict() -> DecodeLimits {
  { max_bytes: 1024 * 1024, max_ops: 50000, max_rle_run: 4096, max_depth: 16, }
}

///|
/// Resolve decode limits with precedence `Preset < Config < Flat`.
#callsite(autofill(loc))
pub fn DecodeLimits::resolve(
  preset? : DecodeLimits,
  config? : DecodeLimits,
  max_bytes? : Int32,
  max_ops? : Int32,
  max_rle_run? : Int32,
  max_depth? : Int32,
  loc~ : SourceLoc,
) -> DecodeLimits {
  let _ = loc
  let base = preset.unwrap_or(DecodeLimits::default())
  let m = @moonknob.Merge::new(@moonknob.Wins::Extra)
  let cfg_bytes = config.map(fn(c) { c.max_bytes })
  let cfg_ops = config.map(fn(c) { c.max_ops })
  let cfg_run = config.map(fn(c) { c.max_rle_run })
  let cfg_depth = config.map(fn(c) { c.max_depth })
  let b1 = m.pick("max_bytes", base.max_bytes, cfg_bytes)
  let o1 = m.pick("max_ops", base.max_ops, cfg_ops)
  let r1 = m.pick("max_rle_run", base.max_rle_run, cfg_run)
  let d1 = m.pick("max_depth", base.max_depth, cfg_depth)
  {
    max_bytes: m.pick("max_bytes", b1, max_bytes),
    max_ops: m.pick("max_ops", o1, max_ops),
    max_rle_run: m.pick("max_rle_run", r1, max_rle_run),
    max_depth: m.pick("max_depth", d1, max_depth),
  }
}

///|
/// Check payload byte length against `max_bytes`.
pub fn DecodeLimits::check_bytes(
  self : DecodeLimits,
  len : Int32,
) -> Unit raise CrdtError {
  if len < 0 {
    raise Refused("negative payload length")
  }
  if len > self.max_bytes {
    raise Exceeded("payload bytes exceed max_bytes")
  }
}

///|
/// Check a single RLE expansion count against `max_rle_run`.
pub fn DecodeLimits::check_rle_run(
  self : DecodeLimits,
  run : Int32,
) -> Unit raise CrdtError {
  if run < 0 {
    raise Refused("negative rle run")
  }
  if run > self.max_rle_run {
    raise Exceeded("rle run exceeds max_rle_run")
  }
}

///|
/// Check nesting recursion depth against `max_depth`.
pub fn DecodeLimits::check_depth(
  self : DecodeLimits,
  depth : Int32,
) -> Unit raise CrdtError {
  if depth < 0 {
    raise Refused("negative nesting depth")
  }
  if depth > self.max_depth {
    raise Exceeded("nesting depth exceeds max_depth")
  }
}

///|
/// Deduct `cost` from `remaining` ops budget, rejecting overflow or exhaustion.
pub fn DecodeLimits::consume_ops(
  remaining : Int32,
  cost : Int32,
) -> Int32 raise CrdtError {
  if cost < 0 {
    raise Refused("negative op cost")
  }
  if cost > remaining {
    raise Exceeded("decoded ops exceed max_ops")
  }
  remaining - cost
}

///|
/// Policy controlling when tombstones and superseded ops are compacted.
#derive(Eq, Debug)
pub(all) struct CompactPolicy {
  min_tombstones : Int32
  max_ops : Int32
}

///|
/// Default compaction thresholds.
pub fn CompactPolicy::default() -> CompactPolicy {
  { min_tombstones: 256, max_ops: 10000, }
}

///|
/// Resolve compaction policy with precedence `Preset < Config < Flat`.
#callsite(autofill(loc))
pub fn CompactPolicy::resolve(
  preset? : CompactPolicy,
  config? : CompactPolicy,
  min_tombstones? : Int32,
  max_ops? : Int32,
  loc~ : SourceLoc,
) -> CompactPolicy {
  let _ = loc
  let base = preset.unwrap_or(CompactPolicy::default())
  let m = @moonknob.Merge::new(@moonknob.Wins::Extra)
  let t1 = m.pick(
    "min_tombstones",
    base.min_tombstones,
    config.map(fn(c) { c.min_tombstones }),
  )
  let o1 = m.pick("max_ops", base.max_ops, config.map(fn(c) { c.max_ops }))
  {
    min_tombstones: m.pick("min_tombstones", t1, min_tombstones),
    max_ops: m.pick("max_ops", o1, max_ops),
  }
}

///|
/// Anti-entropy synchronization configuration.
#derive(Eq, Debug)
pub(all) struct SyncConfig {
  fanout : Int32
  riblt_batch : Int32
}

///|
/// Default anti-entropy sync settings.
pub fn SyncConfig::default() -> SyncConfig {
  { fanout: 4, riblt_batch: 8, }
}

///|
/// Resolve sync configuration with precedence `Preset < Config < Flat`.
#callsite(autofill(loc))
pub fn SyncConfig::resolve(
  preset? : SyncConfig,
  config? : SyncConfig,
  fanout? : Int32,
  riblt_batch? : Int32,
  loc~ : SourceLoc,
) -> SyncConfig {
  let _ = loc
  let base = preset.unwrap_or(SyncConfig::default())
  let m = @moonknob.Merge::new(@moonknob.Wins::Extra)
  let f1 = m.pick("fanout", base.fanout, config.map(fn(c) { c.fanout }))
  let b1 = m.pick(
    "riblt_batch",
    base.riblt_batch,
    config.map(fn(c) { c.riblt_batch }),
  )
  {
    fanout: m.pick("fanout", f1, fanout),
    riblt_batch: m.pick("riblt_batch", b1, riblt_batch),
  }
}

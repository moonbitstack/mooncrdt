///|
/// One coded symbol emitted by a Rateless Invertible Bloom Lookup Table (RIBLT).
#derive(Eq, Debug)
pub struct RibltSymbol {
  count : Int64
  key_sum : UInt64
  hash_sum : UInt64
}

///|
fn splitmix64(x : UInt64) -> UInt64 {
  let mut z = x + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
fn key_hash(key : UInt64) -> UInt64 {
  let h = splitmix64(key ^ 0x517cc1b727220a95UL)
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
/// Deterministic random mapping producing whether `key` maps to coded symbol `idx`.
/// Uses Yang et al. (2024) style geometric/uniform rateless sampling so each symbol
/// captures roughly half of keys with zero prior estimate of difference size.
fn maps_to_symbol(key : UInt64, idx : Int32) -> Bool {
  if idx == 0 {
    return true
  }
  let h = splitmix64(key ^ (idx.to_uint64() * 0x9e3779b97f4a7c15UL))
  let denom = if idx < 4 { 2UL } else { 3UL }
  h % denom == 0UL
}

///|
/// Add or subtract one key into a coded symbol using XOR involution for keys and hashes.
fn RibltSymbol::xor_key(
  self : RibltSymbol,
  key : UInt64,
  sign : Int64,
) -> RibltSymbol {
  {
    count: self.count + sign,
    key_sum: self.key_sum ^ key,
    hash_sum: self.hash_sum ^ key_hash(key),
  }
}

///|
fn RibltSymbol::is_pure(self : RibltSymbol) -> Bool {
  if self.count != 1L && self.count != -1L {
    return false
  }
  key_hash(self.key_sum) == self.hash_sum
}

///|
/// Rateless Invertible Bloom Lookup Table encoder generating an unbounded stream
/// of coded symbols whose decoding cost scales with symmetric difference |Δ|.
#derive(Eq, Debug)
pub struct RibltEncoder {
  keys : Array[UInt64]
  mut next_idx : Int32
}

///|
/// Create an empty RIBLT encoder.
pub fn RibltEncoder::new() -> RibltEncoder {
  { keys: [], next_idx: 0, }
}

///|
/// Add a 64-bit element key to the encoder set.
pub fn RibltEncoder::add_key(self : RibltEncoder, key : UInt64) -> Unit {
  if !self.keys.contains(key) {
    self.keys.push(key)
  }
}

///|
/// Emit the next coded symbol in the rateless stream.
pub fn RibltEncoder::next_symbol(self : RibltEncoder) -> RibltSymbol {
  let idx = self.next_idx
  self.next_idx = self.next_idx + 1
  let mut sym : RibltSymbol = { count: 0L, key_sum: 0UL, hash_sum: 0UL, }
  for k in self.keys {
    if maps_to_symbol(k, idx) {
      sym = sym.xor_key(k, 1L)
    }
  }
  sym
}

///|
/// Emit a batch of `n` consecutive coded symbols.
pub fn RibltEncoder::encode_batch(
  self : RibltEncoder,
  n : Int32,
) -> Array[RibltSymbol] {
  let out : Array[RibltSymbol] = []
  for _i = 0; _i < n; _i = _i + 1 {
    out.push(self.next_symbol())
  }
  out
}

///|
/// Rateless IBLT decoder peeling symmetric difference sets against local keys.
#derive(Eq, Debug)
pub struct RibltDecoder {
  local_keys : Array[UInt64]
  symbols : Array[RibltSymbol]
  remote_found : Array[UInt64]
  local_found : Array[UInt64]
}

///|
/// Create an empty RIBLT decoder.
pub fn RibltDecoder::new() -> RibltDecoder {
  { local_keys: [], symbols: [], remote_found: [], local_found: [], }
}

///|
/// Register a key held locally by the decoder.
pub fn RibltDecoder::add_local(self : RibltDecoder, key : UInt64) -> Unit {
  if !self.local_keys.contains(key) {
    self.local_keys.push(key)
  }
}

///|
/// Feed the next coded symbol from a remote encoder, subtracting known local
/// and already-peeled difference keys.
pub fn RibltDecoder::add_symbol(
  self : RibltDecoder,
  remote : RibltSymbol,
) -> Unit {
  let idx = self.symbols.length()
  let mut sym = remote
  for k in self.local_keys {
    if maps_to_symbol(k, idx) {
      sym = sym.xor_key(k, -1L)
    }
  }
  for k in self.remote_found {
    if maps_to_symbol(k, idx) {
      sym = sym.xor_key(k, -1L)
    }
  }
  for k in self.local_found {
    if maps_to_symbol(k, idx) {
      sym = sym.xor_key(k, 1L)
    }
  }
  self.symbols.push(sym)
}

///|
/// Iteratively peel pure coded symbols until no more keys can be recovered.
pub fn RibltDecoder::try_peel(self : RibltDecoder) -> Int32 {
  let mut peeled = 0
  let mut progressed = true
  while progressed {
    progressed = false
    for i = 0; i < self.symbols.length(); i = i + 1 {
      let sym = self.symbols[i]
      if sym.is_pure() {
        let key = sym.key_sum
        let is_remote = sym.count == 1L
        let sign = if is_remote { -1L } else { 1L }
        if is_remote && !self.remote_found.contains(key) {
          self.remote_found.push(key)
        } else if !is_remote && !self.local_found.contains(key) {
          self.local_found.push(key)
        } else {
          continue
        }
        for j = 0; j < self.symbols.length(); j = j + 1 {
          if maps_to_symbol(key, j) {
            self.symbols[j] = self.symbols[j].xor_key(key, sign)
          }
        }
        peeled = peeled + 1
        progressed = true
      }
    }
  }
  peeled
}

///|
/// Return true when every received coded symbol has peeled cleanly to zero.
pub fn RibltDecoder::is_decoded(self : RibltDecoder) -> Bool {
  if self.symbols.length() == 0 {
    return false
  }
  for s in self.symbols {
    if s.count != 0L || s.key_sum != 0UL || s.hash_sum != 0UL {
      return false
    }
  }
  true
}

///|
/// Return keys present only on the remote peer, sorted ascending.
pub fn RibltDecoder::remote_only(self : RibltDecoder) -> Array[UInt64] {
  let out = self.remote_found.copy()
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
/// Return keys present only locally, sorted ascending.
pub fn RibltDecoder::local_only(self : RibltDecoder) -> Array[UInt64] {
  let out = self.local_found.copy()
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
/// Stateful Sans-I/O anti-entropy reconciliation session wrapping RIBLT.
#derive(Eq, Debug)
pub struct SyncSession {
  encoder : RibltEncoder
  decoder : RibltDecoder
  batch_size : Int32
  mut synced : Bool
}

///|
/// Create a new Sans-I/O sync session over the local key set.
pub fn SyncSession::new(
  local_keys : Array[UInt64],
  batch_size~ : Int32 = 8,
) -> SyncSession {
  let enc = RibltEncoder::new()
  let dec = RibltDecoder::new()
  for k in local_keys {
    enc.add_key(k)
    dec.add_local(k)
  }
  {
    encoder: enc,
    decoder: dec,
    batch_size: if batch_size < 1 {
      1
    } else {
      batch_size
    },
    synced: false,
  }
}

///|
/// Emit the next batch of coded symbols for transmission to a peer.
pub fn SyncSession::next_symbols(self : SyncSession) -> Array[RibltSymbol] {
  self.encoder.encode_batch(self.batch_size)
}

///|
/// Consume a batch of coded symbols from a peer; returns true once converged.
pub fn SyncSession::receive_symbols(
  self : SyncSession,
  batch : Array[RibltSymbol],
) -> Bool {
  for sym in batch {
    self.decoder.add_symbol(sym)
  }
  ignore(self.decoder.try_peel())
  self.synced = self.decoder.is_decoded()
  self.synced
}

///|
/// Return true once reconciliation has decoded the complete symmetric difference.
pub fn SyncSession::is_synced(self : SyncSession) -> Bool {
  self.synced
}

///|
/// Return keys missing locally that the remote peer holds.
pub fn SyncSession::remote_missing(self : SyncSession) -> Array[UInt64] {
  self.decoder.remote_only()
}

///|
/// Return keys missing on the remote peer that the local peer holds.
pub fn SyncSession::local_missing(self : SyncSession) -> Array[UInt64] {
  self.decoder.local_only()
}

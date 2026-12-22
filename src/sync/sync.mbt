///|
/// Hash summary for one replica prefix bucket in a version-vector digest.
#derive(Eq, Debug)
pub struct DigestBucket {
  prefix : String
  hash : UInt64
  count : Int32
}

///|
/// Compact Merkle-style digest summarizing a replica version vector.
#derive(Eq, Debug)
pub struct MerkleDigest {
  root : UInt64
  buckets : Array[DigestBucket]
}

///|
fn fnv1a_byte(h : UInt64, b : UInt64) -> UInt64 {
  (h ^ (b & 0xffUL)) * 1099511628211UL
}

///|
fn fnv1a_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for ch in s {
    acc = fnv1a_byte(acc, ch.to_int().to_uint64())
  }
  fnv1a_byte(acc, 0xffUL)
}

///|
fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut acc = h
  for shift = 0; shift < 64; shift = shift + 8 {
    acc = fnv1a_byte(acc, v >> shift)
  }
  acc
}

///|
/// Build a deterministic Merkle-style digest from a version vector.
pub fn digest_vector(vv : @spec.VersionVector) -> MerkleDigest {
  let entries = vv.to_entries()
  let buckets : Array[DigestBucket] = []
  let mut root = 14695981039346656037UL
  for pair in entries {
    let (rep, seq) = pair
    let mut bh = 14695981039346656037UL
    bh = fnv1a_str(bh, rep)
    bh = fnv1a_u64(bh, seq)
    buckets.push({ prefix: rep, hash: bh, count: 1, })
    root = fnv1a_u64(root, bh)
  }
  { root, buckets, }
}

///|
/// Return sorted replica prefixes whose digest buckets differ or are missing on one side.
pub fn diff_digests(
  local_digest : MerkleDigest,
  remote_digest : MerkleDigest,
) -> Array[String] {
  if local_digest.root == remote_digest.root {
    return []
  }
  let left : Map[String, UInt64] = Map([])
  let right : Map[String, UInt64] = Map([])
  for b in local_digest.buckets {
    left[b.prefix] = b.hash
  }
  for b in remote_digest.buckets {
    right[b.prefix] = b.hash
  }
  let diffs : Array[String] = []
  for k, h in left {
    match right.get(k) {
      Some(rh) => if rh != h { diffs.push(k) }
      None => diffs.push(k)
    }
  }
  for k, _ in right {
    if !left.contains(k) {
      diffs.push(k)
    }
  }
  diffs.sort_by(fn(a, b) { a.compare(b) })
  diffs
}

///|
/// Return sorted `(replica, start_seq, end_seq)` ranges that `local_vv` has ahead of `remote_vv`.
pub fn missing_ranges(
  local_vv : @spec.VersionVector,
  remote_vv : @spec.VersionVector,
) -> Array[(String, UInt64, UInt64)] {
  let out : Array[(String, UInt64, UInt64)] = []
  for pair in local_vv.to_entries() {
    let (rep, lseq) = pair
    let rseq = remote_vv.get(@spec.ReplicaId::new(rep))
    if lseq > rseq {
      out.push((rep, rseq + 1UL, lseq))
    }
  }
  out
}

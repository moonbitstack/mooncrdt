///|
/// Zero-decode metadata header of an `MCS1` columnar document snapshot.
#derive(Eq, Debug)
pub struct SnapshotHeader {
  magic : String
  version : Int32
  op_count : Int32
  key_count : Int32
  rep_count : Int32
}

///|
fn write_rle_u64(buf : Buffer, vals : Array[UInt64]) -> Unit {
  let mut i = 0
  while i < vals.length() {
    let v = vals[i]
    let mut run = 1
    while i + run < vals.length() && vals[i + run] == v {
      run = run + 1
    }
    @leb128.write(buf, v)
    @leb128.write(buf, run.to_uint64())
    i = i + run
  }
}

///|
fn read_rle_u64(
  bs : BytesView,
  at : Int32,
  expected : Int32,
  lim : @spec.DecodeLimits,
) -> (Array[UInt64], Int32) raise DocDecodeError {
  let out : Array[UInt64] = []
  let mut pos = at
  while out.length() < expected {
    let (v, u1) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad rle value")
    }
    pos = pos + u1
    let (run_u, u2) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad rle run length")
    }
    pos = pos + u2
    let run = run_u.to_int()
    lim.check_rle_run(run) catch {
      @spec.CrdtError::Exceeded(m) => raise LimitExceeded(m)
      @spec.CrdtError::Refused(m) => raise MalformedDelta(m)
    }
    if out.length() + run > expected {
      raise MalformedDelta("rle run overflows column")
    }
    for _j = 0; _j < run; _j = _j + 1 {
      out.push(v)
    }
  }
  (out, pos)
}

///|
fn value_tag(v : DocValue?) -> UInt64 {
  match v {
    None => 0UL
    Some(DocValue::Null) => 1UL
    Some(DocValue::Bool(_)) => 2UL
    Some(DocValue::Int(_)) => 3UL
    Some(DocValue::Str(_)) => 4UL
    Some(DocValue::Float(_)) => 5UL
    Some(DocValue::Bytes(_)) => 6UL
    Some(DocValue::List(_)) => 7UL
    Some(DocValue::Map(_)) => 8UL
    Some(DocValue::Counter(_)) => 9UL
    Some(DocValue::Text(_)) => 10UL
  }
}

///|
/// Save a document into an `MCS1` columnar compressed binary snapshot.
/// Columns store dictionaries, RLE replica/key/tag streams, and ZigZag time/seq deltas.
pub fn save_snapshot(doc : DocCrdt) -> Bytes {
  let ops = doc.ops
  let keys : Array[String] = []
  let key_idx : Map[String, Int32] = Map([])
  let reps : Array[String] = []
  let rep_idx : Map[String, Int32] = Map([])
  for op in ops {
    ignore(intern_doc_str(keys, key_idx, op.key))
    ignore(intern_doc_str(reps, rep_idx, op.hlc.replica.as_str()))
  }
  let buf = Buffer()
  buf.write_bytesview(b"MCS1"[:])
  @leb128.write(buf, 1UL)
  @leb128.write(buf, ops.length().to_uint64())
  @leb128.write(buf, keys.length().to_uint64())
  @leb128.write(buf, reps.length().to_uint64())
  for k in keys {
    write_str(buf, k)
  }
  for r in reps {
    write_str(buf, r)
  }
  let col_r : Array[UInt64] = []
  let col_k : Array[UInt64] = []
  let col_l : Array[UInt64] = []
  let col_t : Array[UInt64] = []
  for op in ops {
    col_r.push(rep_idx.get(op.hlc.replica.as_str()).unwrap_or(0).to_uint64())
    col_k.push(key_idx.get(op.key).unwrap_or(0).to_uint64())
    col_l.push(op.hlc.logical.to_uint64())
    col_t.push(value_tag(op.value))
  }
  write_rle_u64(buf, col_r)
  write_rle_u64(buf, col_k)
  let mut prev_wall = 0UL
  for op in ops {
    let dw = (op.hlc.wall_ms - prev_wall).reinterpret_as_int64()
    @leb128.write(buf, zigzag_encode(dw))
    prev_wall = op.hlc.wall_ms
  }
  write_rle_u64(buf, col_l)
  let mut prev_seq = 0UL
  for op in ops {
    let ds = (op.seq - prev_seq).reinterpret_as_int64()
    @leb128.write(buf, zigzag_encode(ds))
    prev_seq = op.seq
  }
  write_rle_u64(buf, col_t)
  for op in ops {
    match op.value {
      None | Some(DocValue::Null) => ()
      Some(DocValue::Bool(b)) =>
        buf.write_byte(if b { b'\x01' } else { b'\x00' })
      Some(DocValue::Int(n)) => @leb128.write(buf, zigzag_encode(n))
      Some(DocValue::Str(s)) | Some(DocValue::Text(s)) => write_str(buf, s)
      Some(DocValue::Float(f)) => @leb128.write(buf, f.reinterpret_as_uint64())
      Some(DocValue::Counter(c)) => @leb128.write(buf, zigzag_encode(c))
      Some(DocValue::Bytes(bs)) => {
        @leb128.write(buf, bs.length().to_uint64())
        buf.write_bytesview(bs[:])
      }
      Some(_) => write_value(buf, op.value, true)
    }
  }
  buf.to_bytes()
}

///|
/// Inspect an `MCS1` snapshot header without decoding any column payloads.
pub fn inspect_header(bs : BytesView) -> SnapshotHeader raise DocDecodeError {
  if bs.length() < 8 ||
    bs[0] != b'M' ||
    bs[1] != b'C' ||
    bs[2] != b'S' ||
    bs[3] != b'1' {
    raise MalformedDelta("bad snapshot magic header")
  }
  let (ver_u, u0) = @leb128.decode(bs, at=4) catch {
    _ => raise MalformedDelta("bad snapshot version")
  }
  let mut pos = 4 + u0
  let (op_u, u1) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad snapshot op count")
  }
  pos = pos + u1
  let (key_u, u2) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad snapshot key count")
  }
  pos = pos + u2
  let (rep_u, _u3) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad snapshot rep count")
  }
  {
    magic: "MCS1",
    version: ver_u.to_int(),
    op_count: op_u.to_int(),
    key_count: key_u.to_int(),
    rep_count: rep_u.to_int(),
  }
}

///|
/// Encode an incremental tail chunk (`MCI1`) holding only operations newer than `base_vv`.
/// Concatenate one or more `MCI1` chunks onto an `MCS1` snapshot for O(Δ) appends.
pub fn save_incremental(doc : DocCrdt, base_vv : @spec.VersionVector) -> Bytes {
  let delta = doc.delta_since(base_vv)
  let body = encode_compact(delta)
  let buf = Buffer()
  buf.write_bytesview(b"MCI1"[:])
  @leb128.write(buf, body.length().to_uint64())
  buf.write_bytesview(body[:])
  buf.to_bytes()
}

///|
/// Load an `MCS1` columnar snapshot plus any trailing `MCI1` incremental chunks.
pub fn load_snapshot(
  bs : BytesView,
  limits? : @spec.DecodeLimits,
) -> Array[DocOp] raise DocDecodeError {
  let lim = limits.unwrap_or(@spec.DecodeLimits::default())
  lim.check_bytes(bs.length()) catch {
    @spec.CrdtError::Exceeded(m) => raise LimitExceeded(m)
    @spec.CrdtError::Refused(m) => raise MalformedDelta(m)
  }
  if bs.length() < 4 ||
    bs[0] != b'M' ||
    bs[1] != b'C' ||
    bs[2] != b'S' ||
    bs[3] != b'1' {
    raise MalformedDelta("bad snapshot magic header")
  }
  let (ver_u, u0) = @leb128.decode(bs, at=4) catch {
    _ => raise MalformedDelta("bad snapshot version")
  }
  if ver_u != 1UL {
    raise MalformedDelta("unsupported snapshot version")
  }
  let mut pos = 4 + u0
  let (op_u, u1) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad snapshot op count")
  }
  pos = pos + u1
  let (key_u, u2) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad snapshot key count")
  }
  pos = pos + u2
  let (rep_u, u3) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad snapshot rep count")
  }
  pos = pos + u3
  let op_count = op_u.to_int()
  let key_count = key_u.to_int()
  let rep_count = rep_u.to_int()
  if op_count < 0 || op_count > lim.max_ops {
    raise LimitExceeded("snapshot op_count exceeds max_ops")
  }
  let keys : Array[String] = []
  for _i = 0; _i < key_count; _i = _i + 1 {
    let (s, np) = read_str(bs, pos)
    keys.push(s)
    pos = np
  }
  let reps : Array[String] = []
  for _i = 0; _i < rep_count; _i = _i + 1 {
    let (s, np) = read_str(bs, pos)
    reps.push(s)
    pos = np
  }
  let (col_r, p1) = read_rle_u64(bs, pos, op_count, lim)
  let (col_k, p2) = read_rle_u64(bs, p1, op_count, lim)
  pos = p2
  let walls : Array[UInt64] = []
  let mut prev_wall = 0UL
  for _i = 0; _i < op_count; _i = _i + 1 {
    let (dw_u, u) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad snapshot wall delta")
    }
    pos = pos + u
    let w = prev_wall + zigzag_decode(dw_u).reinterpret_as_uint64()
    walls.push(w)
    prev_wall = w
  }
  let (col_l, p3) = read_rle_u64(bs, pos, op_count, lim)
  pos = p3
  let seqs : Array[UInt64] = []
  let mut prev_seq = 0UL
  for _i = 0; _i < op_count; _i = _i + 1 {
    let (ds_u, u) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad snapshot seq delta")
    }
    pos = pos + u
    let s = prev_seq + zigzag_decode(ds_u).reinterpret_as_uint64()
    seqs.push(s)
    prev_seq = s
  }
  let (col_t, p4) = read_rle_u64(bs, pos, op_count, lim)
  pos = p4
  let out : Array[DocOp] = []
  for i = 0; i < op_count; i = i + 1 {
    let ri = col_r[i].to_int()
    let ki = col_k[i].to_int()
    if ri < 0 || ri >= reps.length() || ki < 0 || ki >= keys.length() {
      raise MalformedDelta("snapshot index out of range")
    }
    let val : DocValue? = match col_t[i] {
      0UL => None
      1UL => Some(DocValue::Null)
      2UL => {
        if pos >= bs.length() {
          raise MalformedDelta("missing snapshot bool")
        }
        let b = bs[pos] != b'\x00'
        pos = pos + 1
        Some(DocValue::Bool(b))
      }
      3UL => {
        let (raw, u) = @leb128.decode(bs, at=pos) catch {
          _ => raise MalformedDelta("bad snapshot int")
        }
        pos = pos + u
        Some(DocValue::Int(zigzag_decode(raw)))
      }
      4UL => {
        let (s, np) = read_str(bs, pos)
        pos = np
        Some(DocValue::Str(s))
      }
      5UL => {
        let (raw, u) = @leb128.decode(bs, at=pos) catch {
          _ => raise MalformedDelta("bad snapshot float")
        }
        pos = pos + u
        Some(DocValue::Float(raw.reinterpret_as_double()))
      }
      6UL => {
        let (len_u, u) = @leb128.decode(bs, at=pos) catch {
          _ => raise MalformedDelta("bad snapshot bytes len")
        }
        let next = pos + u
        let len = len_u.to_int()
        if len < 0 || next + len > bs.length() {
          raise MalformedDelta("snapshot bytes out of bounds")
        }
        let bbuf = Buffer()
        bbuf.write_bytesview(bs[next:next + len])
        pos = next + len
        Some(DocValue::Bytes(bbuf.to_bytes()))
      }
      9UL => {
        let (raw, u) = @leb128.decode(bs, at=pos) catch {
          _ => raise MalformedDelta("bad snapshot counter")
        }
        pos = pos + u
        Some(DocValue::Counter(zigzag_decode(raw)))
      }
      10UL => {
        let (s, np) = read_str(bs, pos)
        pos = np
        Some(DocValue::Text(s))
      }
      _ => {
        let (v, np) = read_value(bs, pos, true, 0, lim)
        pos = np
        v
      }
    }
    let hlc = @spec.Hlc::new(
      @spec.ReplicaId::new(reps[ri]),
      wall_ms=walls[i],
      logical=col_l[i].to_uint(),
    )
    out.push({ key: keys[ki], value: val, hlc, seq: seqs[i], })
  }
  while pos + 4 <= bs.length() &&
        bs[pos] == b'M' &&
        bs[pos + 1] == b'C' &&
        bs[pos + 2] == b'I' &&
        bs[pos + 3] == b'1' {
    let (clen_u, uc) = @leb128.decode(bs, at=pos + 4) catch {
      _ => raise MalformedDelta("bad incremental chunk length")
    }
    let cstart = pos + 4 + uc
    let clen = clen_u.to_int()
    if clen < 0 || cstart + clen > bs.length() {
      raise MalformedDelta("incremental chunk out of bounds")
    }
    let extra = decode_compact(bs[cstart:cstart + clen], limits=lim)
    for op in extra {
      out.push(op)
    }
    pos = cstart + clen
  }
  out
}

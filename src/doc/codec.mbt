///|
/// Encode operations into the compact LEB128 wire format.
pub fn encode_delta(ops : Array[DocOp]) -> Bytes {
  let buf = Buffer()
  @leb128.write(buf, ops.length().to_uint64())
  for op in ops {
    write_str(buf, op.key)
    write_str(buf, op.hlc.replica.as_str())
    @leb128.write(buf, op.hlc.wall_ms)
    @leb128.write(buf, op.hlc.logical.to_uint64())
    @leb128.write(buf, op.seq)
    write_value(buf, op.value, false)
  }
  buf.to_bytes()
}

///|
/// Decode a LEB128 wire delta into operations with quota enforcement.
pub fn decode_delta(
  bs : BytesView,
  limits? : @spec.DecodeLimits,
) -> Array[DocOp] raise DocDecodeError {
  let lim = limits.unwrap_or(@spec.DecodeLimits::default())
  lim.check_bytes(bs.length()) catch {
    @spec.CrdtError::Exceeded(m) => raise LimitExceeded(m)
    @spec.CrdtError::Refused(m) => raise MalformedDelta(m)
  }
  let (count_u, used0) = @leb128.decode(bs, at=0) catch {
    _ => raise MalformedDelta("bad op count")
  }
  let mut pos = used0
  let count = count_u.to_int()
  if count < 0 || count > lim.max_ops {
    raise LimitExceeded("op count exceeds max_ops")
  }
  let out : Array[DocOp] = []
  for _i = 0; _i < count; _i = _i + 1 {
    let (key, p1) = read_str(bs, pos)
    let (rep_str, p2) = read_str(bs, p1)
    let (wall_ms, u3) = @leb128.decode(bs, at=p2) catch {
      _ => raise MalformedDelta("bad wall_ms")
    }
    let p3 = p2 + u3
    let (logical_u, u4) = @leb128.decode(bs, at=p3) catch {
      _ => raise MalformedDelta("bad logical")
    }
    let p4 = p3 + u4
    let (seq, u5) = @leb128.decode(bs, at=p4) catch {
      _ => raise MalformedDelta("bad seq")
    }
    let (value, p6) = read_value(bs, p4 + u5, false, 0, lim)
    pos = p6
    let hlc = @spec.Hlc::new(
      @spec.ReplicaId::new(rep_str),
      wall_ms~,
      logical=logical_u.to_uint(),
    )
    out.push({ key, value, hlc, seq, })
  }
  out
}

///|
/// Encode operations with interned string tables and delta-coded clocks (`MDC1`).
pub fn encode_compact(ops : Array[DocOp]) -> Bytes {
  let keys : Array[String] = []
  let key_idx : Map[String, Int32] = Map([])
  let reps : Array[String] = []
  let rep_idx : Map[String, Int32] = Map([])
  for op in ops {
    ignore(intern_doc_str(keys, key_idx, op.key))
    ignore(intern_doc_str(reps, rep_idx, op.hlc.replica.as_str()))
  }
  let buf = Buffer()
  buf.write_bytesview(b"MDC1"[:])
  @leb128.write(buf, keys.length().to_uint64())
  for k in keys {
    write_str(buf, k)
  }
  @leb128.write(buf, reps.length().to_uint64())
  for r in reps {
    write_str(buf, r)
  }
  @leb128.write(buf, ops.length().to_uint64())
  let mut prev_wall = 0UL
  let mut prev_seq = 0UL
  for op in ops {
    @leb128.write(buf, key_idx.get(op.key).unwrap_or(0).to_uint64())
    @leb128.write(
      buf,
      rep_idx.get(op.hlc.replica.as_str()).unwrap_or(0).to_uint64(),
    )
    let dw = (op.hlc.wall_ms - prev_wall).reinterpret_as_int64()
    @leb128.write(buf, zigzag_encode(dw))
    prev_wall = op.hlc.wall_ms
    @leb128.write(buf, op.hlc.logical.to_uint64())
    let ds = (op.seq - prev_seq).reinterpret_as_int64()
    @leb128.write(buf, zigzag_encode(ds))
    prev_seq = op.seq
    write_value(buf, op.value, true)
  }
  buf.to_bytes()
}

///|
/// Decode a compact delta stream (`MDC1`) back into operations with quota enforcement.
pub fn decode_compact(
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
    bs[1] != b'D' ||
    bs[2] != b'C' ||
    bs[3] != b'1' {
    raise MalformedDelta("bad compact magic header")
  }
  let (key_count_u, uk) = @leb128.decode(bs, at=4) catch {
    _ => raise MalformedDelta("bad key table count")
  }
  let mut pos = 4 + uk
  let key_count = key_count_u.to_int()
  if key_count < 0 || key_count > lim.max_ops {
    raise LimitExceeded("key table exceeds max_ops")
  }
  let keys : Array[String] = []
  for _i = 0; _i < key_count; _i = _i + 1 {
    let (s, next_p) = read_str(bs, pos)
    keys.push(s)
    pos = next_p
  }
  let (rep_count_u, ur) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad replica table count")
  }
  pos = pos + ur
  let rep_count = rep_count_u.to_int()
  if rep_count < 0 || rep_count > lim.max_ops {
    raise LimitExceeded("replica table exceeds max_ops")
  }
  let reps : Array[String] = []
  for _i = 0; _i < rep_count; _i = _i + 1 {
    let (s, next_p) = read_str(bs, pos)
    reps.push(s)
    pos = next_p
  }
  let (op_count_u, uo) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedDelta("bad compact op count")
  }
  pos = pos + uo
  let op_count = op_count_u.to_int()
  if op_count < 0 || op_count > lim.max_ops {
    raise LimitExceeded("compact op count exceeds max_ops")
  }
  let out : Array[DocOp] = []
  let mut prev_wall = 0UL
  let mut prev_seq = 0UL
  for _i = 0; _i < op_count; _i = _i + 1 {
    let (ki_u, u1) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad key index")
    }
    pos = pos + u1
    let (ri_u, u2) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad replica index")
    }
    pos = pos + u2
    let ki = ki_u.to_int()
    let ri = ri_u.to_int()
    if ki < 0 || ki >= keys.length() || ri < 0 || ri >= reps.length() {
      raise MalformedDelta("table index out of range")
    }
    let (dw_u, u3) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad wall_ms delta")
    }
    pos = pos + u3
    let wall_ms = prev_wall + zigzag_decode(dw_u).reinterpret_as_uint64()
    prev_wall = wall_ms
    let (logical_u, u4) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad logical")
    }
    pos = pos + u4
    let (ds_u, u5) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedDelta("bad seq delta")
    }
    pos = pos + u5
    let seq = prev_seq + zigzag_decode(ds_u).reinterpret_as_uint64()
    prev_seq = seq
    let (value, p6) = read_value(bs, pos, true, 0, lim)
    pos = p6
    let hlc = @spec.Hlc::new(
      @spec.ReplicaId::new(reps[ri]),
      wall_ms~,
      logical=logical_u.to_uint(),
    )
    out.push({ key: keys[ki], value, hlc, seq, })
  }
  out
}

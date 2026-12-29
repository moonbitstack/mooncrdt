///|
/// Errors raised when decoding a run-length encoded text update fails.
#derive(Eq, Debug)
pub suberror TextDecodeError {
  MalformedUpdate(String)
  LimitExceeded(String)
}

///|
fn write_text_str(buf : Buffer, s : String) -> Unit {
  let bytes = @utf8.encode(s)
  @leb128.write(buf, bytes.length().to_uint64())
  buf.write_bytesview(bytes[:])
}

///|
fn read_text_str(
  bs : BytesView,
  at : Int32,
) -> (String, Int32) raise TextDecodeError {
  let (len_u, used) = @leb128.decode(bs, at~) catch {
    _ => raise MalformedUpdate("bad string length")
  }
  let next = at + used
  let len = len_u.to_int()
  if len < 0 || next + len > bs.length() {
    raise MalformedUpdate("string out of bounds")
  }
  let s = @utf8.decode(bs[next:next + len]) catch {
    _ => raise MalformedUpdate("invalid utf8")
  }
  (s, next + len)
}

///|
fn intern_replica(
  table : Array[String],
  index : Map[String, Int32],
  rep : String,
) -> Int32 {
  match index.get(rep) {
    Some(i) => i
    None => {
      let i = table.length()
      table.push(rep)
      index[rep] = i
      i
    }
  }
}

///|
fn write_opt_item_id(
  buf : Buffer,
  id : ItemId?,
  index : Map[String, Int32],
) -> Unit {
  match id {
    None => buf.write_byte(b'\x00')
    Some(v) => {
      buf.write_byte(b'\x01')
      @leb128.write(buf, index.get(v.replica.as_str()).unwrap_or(0).to_uint64())
      @leb128.write(buf, v.seq)
    }
  }
}

///|
fn read_opt_item_id(
  bs : BytesView,
  at : Int32,
  table : Array[String],
) -> (ItemId?, Int32) raise TextDecodeError {
  if at >= bs.length() {
    raise MalformedUpdate("missing origin tag")
  }
  let tag = bs[at]
  if tag == b'\x00' {
    return (None, at + 1)
  }
  if tag != b'\x01' {
    raise MalformedUpdate("unknown origin tag")
  }
  let (rep_u, u1) = @leb128.decode(bs, at=at + 1) catch {
    _ => raise MalformedUpdate("bad origin replica index")
  }
  let rep_idx = rep_u.to_int()
  if rep_idx < 0 || rep_idx >= table.length() {
    raise MalformedUpdate("origin replica out of range")
  }
  let (seq, u2) = @leb128.decode(bs, at=at + 1 + u1) catch {
    _ => raise MalformedUpdate("bad origin seq")
  }
  (
    Some({ replica: @spec.ReplicaId::new(table[rep_idx]), seq, }),
    at + 1 + u1 + u2,
  )
}

///|
/// Encode text items into a compact run-length compressed binary update (`MYU1`).
pub fn encode_update(items : Array[YataItem]) -> Bytes {
  let table : Array[String] = []
  let index : Map[String, Int32] = Map([])
  for it in items {
    ignore(intern_replica(table, index, it.id.replica.as_str()))
    match it.origin_left {
      Some(l) => ignore(intern_replica(table, index, l.replica.as_str()))
      None => ()
    }
    match it.origin_right {
      Some(r) => ignore(intern_replica(table, index, r.replica.as_str()))
      None => ()
    }
  }
  let runs : Array[(ItemId, ItemId?, ItemId?, Bool, String)] = []
  let mut i = 0
  while i < items.length() {
    let head = items[i]
    let buf = StringBuilder()
    buf.write_string(head.text)
    let mut prev_seq = head.id.seq
    let mut j = i + 1
    while j < items.length() {
      let cur = items[j]
      let expected_left : ItemId? = Some({
        replica: head.id.replica,
        seq: prev_seq,
      })
      if cur.id.replica == head.id.replica &&
        cur.id.seq == prev_seq + 1UL &&
        cur.origin_left == expected_left &&
        cur.origin_right == head.origin_right &&
        cur.deleted == head.deleted {
        buf.write_string(cur.text)
        prev_seq = cur.id.seq
        j = j + 1
      } else {
        break
      }
    }
    runs.push(
      (
        head.id,
        head.origin_left,
        head.origin_right,
        head.deleted,
        buf.to_string(),
      ),
    )
    i = j
  }
  let out = Buffer()
  out.write_bytesview(b"MYU1"[:])
  @leb128.write(out, table.length().to_uint64())
  for rep in table {
    write_text_str(out, rep)
  }
  @leb128.write(out, runs.length().to_uint64())
  for run in runs {
    let (id, left, right, deleted, chunk) = run
    @leb128.write(out, index.get(id.replica.as_str()).unwrap_or(0).to_uint64())
    @leb128.write(out, id.seq)
    write_opt_item_id(out, left, index)
    write_opt_item_id(out, right, index)
    out.write_byte(if deleted { b'\x01' } else { b'\x00' })
    write_text_str(out, chunk)
  }
  out.to_bytes()
}

///|
/// Decode a run-length compressed binary text update (`MYU1`) back into items,
/// enforcing `limits` inside the decode loop before expanding runs.
pub fn decode_update(
  bs : BytesView,
  limits? : @spec.DecodeLimits,
) -> Array[YataItem] raise TextDecodeError {
  let lim = limits.unwrap_or(@spec.DecodeLimits::default())
  lim.check_bytes(bs.length()) catch {
    @spec.CrdtError::Exceeded(m) => raise LimitExceeded(m)
    @spec.CrdtError::Refused(m) => raise MalformedUpdate(m)
  }
  if bs.length() < 4 ||
    bs[0] != b'M' ||
    bs[1] != b'Y' ||
    bs[2] != b'U' ||
    bs[3] != b'1' {
    raise MalformedUpdate("bad magic header")
  }
  let (tab_len_u, u0) = @leb128.decode(bs, at=4) catch {
    _ => raise MalformedUpdate("bad replica table count")
  }
  let mut pos = 4 + u0
  let tab_len = tab_len_u.to_int()
  if tab_len < 0 || tab_len > lim.max_ops {
    raise LimitExceeded("replica table exceeds max_ops")
  }
  let table : Array[String] = []
  for _i = 0; _i < tab_len; _i = _i + 1 {
    let (rep, next_p) = read_text_str(bs, pos)
    table.push(rep)
    pos = next_p
  }
  let (run_count_u, u1) = @leb128.decode(bs, at=pos) catch {
    _ => raise MalformedUpdate("bad run count")
  }
  pos = pos + u1
  let run_count = run_count_u.to_int()
  if run_count < 0 || run_count > lim.max_ops {
    raise LimitExceeded("run count exceeds max_ops")
  }
  let out : Array[YataItem] = []
  let mut remaining = lim.max_ops
  for _r = 0; _r < run_count; _r = _r + 1 {
    let (rep_u, ur) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedUpdate("bad run replica index")
    }
    pos = pos + ur
    let rep_idx = rep_u.to_int()
    if rep_idx < 0 || rep_idx >= table.length() {
      raise MalformedUpdate("run replica out of range")
    }
    let rep = @spec.ReplicaId::new(table[rep_idx])
    let (start_seq, us) = @leb128.decode(bs, at=pos) catch {
      _ => raise MalformedUpdate("bad run seq")
    }
    pos = pos + us
    let (origin_left, pl) = read_opt_item_id(bs, pos, table)
    let (origin_right, pr) = read_opt_item_id(bs, pl, table)
    if pr >= bs.length() {
      raise MalformedUpdate("missing deleted flag")
    }
    let deleted = bs[pr] != b'\x00'
    let (chunk, pc) = read_text_str(bs, pr + 1)
    pos = pc
    let mut seq = start_seq
    let mut cur_left = origin_left
    let mut run_len = 0
    for ch in chunk {
      run_len = run_len + 1
      lim.check_rle_run(run_len) catch {
        @spec.CrdtError::Exceeded(m) => raise LimitExceeded(m)
        @spec.CrdtError::Refused(m) => raise MalformedUpdate(m)
      }
      remaining = @spec.DecodeLimits::consume_ops(remaining, 1) catch {
        @spec.CrdtError::Exceeded(m) => raise LimitExceeded(m)
        @spec.CrdtError::Refused(m) => raise MalformedUpdate(m)
      }
      let id : ItemId = { replica: rep, seq, }
      out.push({
        id,
        origin_left: cur_left,
        origin_right,
        text: ch.to_string(),
        deleted,
      })
      cur_left = Some(id)
      seq = seq + 1UL
    }
  }
  out
}

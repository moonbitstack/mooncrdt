// Session state for the dual-replica showcase. Every value in the returned JSON
// comes from the library: the glue only dispatches commands and serialises the
// observable states, deltas and wire bytes.

///|
priv struct SyncInfo {
  mode : String
  wire : String
  a2b_bytes : Int32
  b2a_bytes : Int32
  a2b_hex : String
  b2a_hex : String
  a2b_items : Int32
  b2a_items : Int32
}

///|
priv struct Session {
  mut tick : UInt64
  mut counter_a : @state.PNCounter
  mut counter_b : @state.PNCounter
  mut clock_a : @spec.Hlc
  mut clock_b : @spec.Hlc
  mut reg_a : @state.LwwRegister[String]
  mut reg_b : @state.LwwRegister[String]
  mut set_a : @state.OrSet[String]
  mut set_b : @state.OrSet[String]
  mut doc_a : @doc.DocCrdt
  mut doc_b : @doc.DocCrdt
  mut text_a : @text.YataText
  mut text_b : @text.YataText
}

///|
fn empty_info() -> SyncInfo {
  {
    mode: "ordered",
    wire: "state-join",
    a2b_bytes: 0,
    b2a_bytes: 0,
    a2b_hex: "",
    b2a_hex: "",
    a2b_items: 0,
    b2a_items: 0,
  }
}

///|
fn Session::new() -> Session {
  let a = @spec.ReplicaId::new("a")
  let b = @spec.ReplicaId::new("b")
  let clock_a = @spec.Hlc::new(a)
  let clock_b = @spec.Hlc::new(b)
  {
    tick: 0UL,
    counter_a: @state.PNCounter::new(),
    counter_b: @state.PNCounter::new(),
    clock_a,
    clock_b,
    reg_a: @state.LwwRegister::new("draft", clock_a),
    reg_b: @state.LwwRegister::new("draft", clock_b),
    set_a: @state.OrSet::new(),
    set_b: @state.OrSet::new(),
    doc_a: @doc.DocCrdt::new(a),
    doc_b: @doc.DocCrdt::new(b),
    text_a: @text.YataText::new(a),
    text_b: @text.YataText::new(b),
  }
}

///|
let session : Session = Session::new()

///|
fn hex_digit(n : Int32) -> String {
  match n {
    0 => "0"
    1 => "1"
    2 => "2"
    3 => "3"
    4 => "4"
    5 => "5"
    6 => "6"
    7 => "7"
    8 => "8"
    9 => "9"
    10 => "a"
    11 => "b"
    12 => "c"
    13 => "d"
    14 => "e"
    _ => "f"
  }
}

///|
fn escape_json(s : String) -> String {
  let buf = StringBuilder()
  for c in s {
    if c == '"' {
      buf.write_string("\\\"")
    } else if c == '\\' {
      buf.write_string("\\\\")
    } else if c == '\n' {
      buf.write_string("\\n")
    } else if c == '\r' {
      buf.write_string("\\r")
    } else if c == '\t' {
      buf.write_string("\\t")
    } else if c.to_int() < 0x20 {
      let n = c.to_int() & 0xFF
      buf.write_string("\\u00")
      buf.write_string(hex_digit((n >> 4) & 0xF))
      buf.write_string(hex_digit(n & 0xF))
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn q(s : String) -> String {
  "\"" + escape_json(s) + "\""
}

///|
fn to_hex(bs : Bytes) -> String {
  let buf = StringBuilder()
  for b in bs {
    let n = b.to_int() & 0xFF
    buf.write_string(hex_digit((n >> 4) & 0xF))
    buf.write_string(hex_digit(n & 0xF))
  }
  buf.to_string()
}

///|
fn split_bar(s : String) -> Array[String] {
  let out : Array[String] = []
  let mut buf = StringBuilder()
  for c in s {
    if c == '|' {
      out.push(buf.to_string())
      buf = StringBuilder()
    } else {
      buf.write_char(c)
    }
  }
  out.push(buf.to_string())
  out
}

///|
fn join_from(parts : Array[String], start : Int32) -> String {
  let buf = StringBuilder()
  for i = start; i < parts.length(); i = i + 1 {
    if i > start {
      buf.write_char('|')
    }
    buf.write_string(parts[i])
  }
  buf.to_string()
}

///|
fn parse_u64(s : String) -> UInt64 {
  let mut n = 0UL
  let mut seen = false
  for c in s {
    if c >= '0' && c <= '9' {
      seen = true
      n = n * 10UL + (c.to_int() - '0'.to_int()).to_uint64()
    } else {
      break
    }
  }
  if seen && n > 0UL {
    n
  } else {
    1UL
  }
}

///|
fn parse_i64(s : String) -> Int64 {
  let mut n = 0L
  let mut neg = false
  let mut started = false
  for c in s {
    if c == '-' && !started {
      neg = true
    } else if c >= '0' && c <= '9' {
      started = true
      n = n * 10L + (c.to_int() - '0'.to_int()).to_int64()
    } else {
      break
    }
  }
  if neg {
    -n
  } else {
    n
  }
}

///|
fn split_kv(s : String) -> (String, String) {
  let key = StringBuilder()
  let value = StringBuilder()
  let mut after = false
  for c in s {
    if !after && c == '=' {
      after = true
    } else if after {
      value.write_char(c)
    } else {
      key.write_char(c)
    }
  }
  let k = key.to_string()
  let v = value.to_string()
  if k == "" {
    ("field", v)
  } else {
    (k, v)
  }
}

///|
fn char_count(s : String) -> Int32 {
  let mut n = 0
  for _c in s {
    n = n + 1
  }
  n
}

///|
fn sorted_strings(items : Array[String]) -> Array[String] {
  let out = items.copy()
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
fn doc_keys(d : @doc.DocCrdt) -> Array[String] {
  let keys : Array[String] = []
  for op in d.ops {
    if !keys.contains(op.key) {
      keys.push(op.key)
    }
  }
  sorted_strings(keys)
}

///|
fn doc_fields_equal(a : @doc.DocCrdt, b : @doc.DocCrdt) -> Bool {
  for key in doc_keys(a) {
    if a.get(key) != b.get(key) {
      return false
    }
  }
  for key in doc_keys(b) {
    if a.get(key) != b.get(key) {
      return false
    }
  }
  true
}

///|
fn sets_equal(a : @state.OrSet[String], b : @state.OrSet[String]) -> Bool {
  sorted_strings(a.elements()) == sorted_strings(b.elements())
}

///|
fn hlc_text(h : @spec.Hlc) -> String {
  h.wall_ms.to_string() + ":" + h.logical.to_string() + ":" + h.replica.as_str()
}

///|
fn Session::reset_channel(self : Session, scenario : String) -> Unit {
  match scenario {
    "counter" => {
      self.counter_a = @state.PNCounter::new()
      self.counter_b = @state.PNCounter::new()
    }
    "register" => {
      let a = @spec.ReplicaId::new("a")
      let b = @spec.ReplicaId::new("b")
      self.clock_a = @spec.Hlc::new(a)
      self.clock_b = @spec.Hlc::new(b)
      self.reg_a = @state.LwwRegister::new("draft", self.clock_a)
      self.reg_b = @state.LwwRegister::new("draft", self.clock_b)
    }
    "orset" => {
      self.set_a = @state.OrSet::new()
      self.set_b = @state.OrSet::new()
    }
    "doc" => {
      self.doc_a = @doc.DocCrdt::new(@spec.ReplicaId::new("a"))
      self.doc_b = @doc.DocCrdt::new(@spec.ReplicaId::new("b"))
    }
    "text" => {
      self.text_a = @text.YataText::new(@spec.ReplicaId::new("a"))
      self.text_b = @text.YataText::new(@spec.ReplicaId::new("b"))
    }
    _ => ()
  }
}

///|
fn Session::write_hlc(self : Session, side : String) -> @spec.Hlc {
  self.tick = self.tick + 1UL
  if side == "a" {
    self.clock_a = self.clock_a.tick(self.tick)
    self.clock_a
  } else {
    self.clock_b = self.clock_b.tick(self.tick)
    self.clock_b
  }
}

///|
fn Session::act(
  self : Session,
  scenario : String,
  side : String,
  op : String,
  arg : String,
) -> Unit {
  match scenario {
    "counter" => {
      let replica = @spec.ReplicaId::new(side)
      let delta = parse_u64(arg)
      if side == "a" {
        if op == "dec" {
          self.counter_a.dec(replica, delta~)
        } else {
          self.counter_a.inc(replica, delta~)
        }
      } else if op == "dec" {
        self.counter_b.dec(replica, delta~)
      } else {
        self.counter_b.inc(replica, delta~)
      }
    }
    "register" => {
      let hlc = self.write_hlc(side)
      if side == "a" {
        self.reg_a = self.reg_a.set(arg, hlc)
      } else {
        self.reg_b = self.reg_b.set(arg, hlc)
      }
    }
    "orset" => {
      let item = if arg == "" { "x" } else { arg }
      let replica = @spec.ReplicaId::new(side)
      if side == "a" {
        if op == "remove" {
          self.set_a.remove(item)
        } else {
          self.set_a.add(replica, item)
        }
      } else if op == "remove" {
        self.set_b.remove(item)
      } else {
        self.set_b.add(replica, item)
      }
    }
    "doc" => {
      let (key, value) = split_kv(arg)
      self.tick = self.tick + 1UL
      let now_ms = self.tick
      let run = fn(d : @doc.DocCrdt) -> Unit {
        match op {
          "delete" => d.delete(key, now_ms~)
          "put-int" => d.put(key, @doc.DocValue::Int(parse_i64(value)), now_ms~)
          "put-bool" =>
            d.put(
              key,
              @doc.DocValue::Bool(value == "true" || value == "1"),
              now_ms~,
            )
          "put-null" => d.put(key, @doc.DocValue::Null, now_ms~)
          _ => d.put(key, @doc.DocValue::Str(value), now_ms~)
        }
      }
      if side == "a" {
        run(self.doc_a)
      } else {
        run(self.doc_b)
      }
    }
    "text" =>
      if side == "a" {
        if op == "delete" {
          let n = char_count(self.text_a.to_string())
          if n > 0 {
            self.text_a.delete(n - 1, 1)
          }
        } else if arg != "" {
          self.text_a.insert(999999, arg)
        }
      } else if op == "delete" {
        let n = char_count(self.text_b.to_string())
        if n > 0 {
          self.text_b.delete(n - 1, 1)
        }
      } else if arg != "" {
        self.text_b.insert(999999, arg)
      }
    _ => ()
  }
}

///|
fn Session::converged(self : Session, scenario : String) -> Bool {
  match scenario {
    "counter" => self.counter_a == self.counter_b
    "register" => self.reg_a == self.reg_b
    "orset" => sets_equal(self.set_a, self.set_b)
    "doc" =>
      doc_fields_equal(self.doc_a, self.doc_b) &&
      self.doc_a.state_vector().to_entries() ==
      self.doc_b.state_vector().to_entries()
    "text" =>
      self.text_a.to_string() == self.text_b.to_string() &&
      self.text_a.state_vector().to_entries() ==
      self.text_b.state_vector().to_entries()
    _ => true
  }
}

///|
fn Session::sync(self : Session, scenario : String, mode : String) -> SyncInfo {
  let reverse = mode == "reverse"
  match scenario {
    "counter" => {
      let merged_a = self.counter_a.merge(self.counter_b)
      let merged_b = self.counter_b.merge(self.counter_a)
      self.counter_a = merged_a
      self.counter_b = merged_b
      { ..empty_info(), mode, wire: "state-join", }
    }
    "register" => {
      let merged_a = self.reg_a.merge(self.reg_b)
      let merged_b = self.reg_b.merge(self.reg_a)
      self.reg_a = merged_a
      self.reg_b = merged_b
      { ..empty_info(), mode, wire: "state-join", }
    }
    "orset" => {
      let merged_a = self.set_a.merge(self.set_b)
      let merged_b = self.set_b.merge(self.set_a)
      self.set_a = merged_a
      self.set_b = merged_b
      { ..empty_info(), mode, wire: "state-join", }
    }
    "doc" => {
      let delta_a = self.doc_a.delta_since(self.doc_b.state_vector())
      let delta_b = self.doc_b.delta_since(self.doc_a.state_vector())
      let wire_a = @doc.encode_delta(delta_a)
      let wire_b = @doc.encode_delta(delta_b)
      let apply_a = fn() -> Unit {
        self.doc_b.apply_delta(@doc.decode_delta(wire_a[:]) catch { _ => [] })
      }
      let apply_b = fn() -> Unit {
        self.doc_a.apply_delta(@doc.decode_delta(wire_b[:]) catch { _ => [] })
      }
      if reverse {
        apply_b()
        apply_a()
      } else {
        apply_a()
        apply_b()
      }
      {
        mode,
        wire: "delta-bytes",
        a2b_bytes: wire_a.length(),
        b2a_bytes: wire_b.length(),
        a2b_hex: to_hex(wire_a),
        b2a_hex: to_hex(wire_b),
        a2b_items: delta_a.length(),
        b2a_items: delta_b.length(),
      }
    }
    "text" => {
      let delta_a = self.text_a.delta_since(self.text_b.state_vector())
      let delta_b = self.text_b.delta_since(self.text_a.state_vector())
      if reverse {
        self.text_a.apply_delta(delta_b)
        self.text_b.apply_delta(delta_a)
      } else {
        self.text_b.apply_delta(delta_a)
        self.text_a.apply_delta(delta_b)
      }
      {
        ..empty_info(),
        mode,
        wire: "item-delta",
        a2b_items: delta_a.length(),
        b2a_items: delta_b.length(),
      }
    }
    _ => empty_info()
  }
}

///|
fn vector_json(v : @spec.VersionVector) -> String {
  let buf = StringBuilder()
  buf.write_string("[")
  let entries = v.to_entries()
  for i = 0; i < entries.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string(
      "[" + q(entries[i].0) + "," + q(entries[i].1.to_string()) + "]",
    )
  }
  buf.write_string("]")
  buf.to_string()
}

///|
fn doc_fields_json(d : @doc.DocCrdt) -> String {
  let buf = StringBuilder()
  buf.write_string("[")
  let keys = doc_keys(d)
  for i = 0; i < keys.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    let key = keys[i]
    buf.write_string("{\"key\":" + q(key) + ",\"kind\":")
    match d.get(key) {
      Some(@doc.DocValue::Null) => buf.write_string("\"null\",\"value\":\"\"")
      Some(@doc.DocValue::Bool(b)) =>
        buf.write_string("\"bool\",\"value\":" + q(b.to_string()))
      Some(@doc.DocValue::Int(n)) =>
        buf.write_string("\"int\",\"value\":" + q(n.to_string()))
      Some(@doc.DocValue::Str(s)) | Some(@doc.DocValue::Text(s)) =>
        buf.write_string("\"str\",\"value\":" + q(s))
      Some(@doc.DocValue::Float(f)) =>
        buf.write_string("\"float\",\"value\":" + q(f.to_string()))
      Some(@doc.DocValue::Counter(n)) =>
        buf.write_string("\"counter\",\"value\":" + q(n.to_string()))
      Some(other) =>
        buf.write_string("\"json\",\"value\":" + q(other.to_json().stringify()))
      None => buf.write_string("\"absent\",\"value\":\"\"")
    }
    buf.write_string("}")
  }
  buf.write_string("]")
  buf.to_string()
}

///|
fn elements_json(items : Array[String]) -> String {
  let buf = StringBuilder()
  buf.write_string("[")
  let sorted = sorted_strings(items)
  for i = 0; i < sorted.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string(q(sorted[i]))
  }
  buf.write_string("]")
  buf.to_string()
}

///|
fn counter_json(c : @state.PNCounter) -> String {
  let pos_a = c.pos.slots.get("a").unwrap_or(0UL)
  let pos_b = c.pos.slots.get("b").unwrap_or(0UL)
  let neg_a = c.neg.slots.get("a").unwrap_or(0UL)
  let neg_b = c.neg.slots.get("b").unwrap_or(0UL)
  let pos_slots = "{\"a\":" +
    q(pos_a.to_string()) +
    ",\"b\":" +
    q(pos_b.to_string()) +
    "}"
  let neg_slots = "{\"a\":" +
    q(neg_a.to_string()) +
    ",\"b\":" +
    q(neg_b.to_string()) +
    "}"
  "{\"value\":" +
  q(c.value().to_string()) +
  ",\"positive\":" +
  q(c.pos.value().to_string()) +
  ",\"negative\":" +
  q(c.neg.value().to_string()) +
  ",\"posSlots\":" +
  pos_slots +
  ",\"negSlots\":" +
  neg_slots +
  "}"
}

///|
fn orset_json(s : @state.OrSet[String]) -> String {
  let mut live_tags = 0
  for _item, dots in s.adds {
    live_tags = live_tags + dots.length()
  }
  let tombstones = s.context().cloud_len()
  "{\"elements\":" +
  elements_json(s.elements()) +
  ",\"liveTags\":" +
  q(live_tags.to_string()) +
  ",\"tombstones\":" +
  q(tombstones.to_string()) +
  "}"
}

///|
fn text_json(t : @text.YataText) -> String {
  let mut deleted = 0
  for item in t.items {
    if item.deleted {
      deleted = deleted + 1
    }
  }
  let visible = t.to_string()
  "{\"text\":" +
  q(visible) +
  ",\"visible\":" +
  q(char_count(visible).to_string()) +
  ",\"items\":" +
  q(t.items.length().to_string()) +
  ",\"deleted\":" +
  q(deleted.to_string()) +
  "}"
}

///|
fn Session::state_a(self : Session, scenario : String) -> String {
  match scenario {
    "counter" => counter_json(self.counter_a)
    "register" =>
      "{\"value\":" +
      q(self.reg_a.get()) +
      ",\"hlc\":" +
      q(hlc_text(self.reg_a.hlc)) +
      "}"
    "orset" => orset_json(self.set_a)
    "doc" =>
      "{\"fields\":" +
      doc_fields_json(self.doc_a) +
      ",\"ops\":" +
      q(self.doc_a.ops.length().to_string()) +
      "}"
    "text" => text_json(self.text_a)
    _ => "{}"
  }
}

///|
fn Session::state_b(self : Session, scenario : String) -> String {
  match scenario {
    "counter" => counter_json(self.counter_b)
    "register" =>
      "{\"value\":" +
      q(self.reg_b.get()) +
      ",\"hlc\":" +
      q(hlc_text(self.reg_b.hlc)) +
      "}"
    "orset" => orset_json(self.set_b)
    "doc" =>
      "{\"fields\":" +
      doc_fields_json(self.doc_b) +
      ",\"ops\":" +
      q(self.doc_b.ops.length().to_string()) +
      "}"
    "text" => text_json(self.text_b)
    _ => "{}"
  }
}

///|
fn Session::vector_a(self : Session, scenario : String) -> String {
  match scenario {
    "doc" => vector_json(self.doc_a.state_vector())
    "text" => vector_json(self.text_a.state_vector())
    _ => "[]"
  }
}

///|
fn Session::vector_b(self : Session, scenario : String) -> String {
  match scenario {
    "doc" => vector_json(self.doc_b.state_vector())
    "text" => vector_json(self.text_b.state_vector())
    _ => "[]"
  }
}

///|
fn info_json(info : SyncInfo?) -> String {
  match info {
    None => "null"
    Some(info) =>
      "{\"mode\":" +
      q(info.mode) +
      ",\"wire\":" +
      q(info.wire) +
      ",\"a2bBytes\":" +
      info.a2b_bytes.to_string() +
      ",\"b2aBytes\":" +
      info.b2a_bytes.to_string() +
      ",\"a2bHex\":" +
      q(info.a2b_hex) +
      ",\"b2aHex\":" +
      q(info.b2a_hex) +
      ",\"a2bItems\":" +
      info.a2b_items.to_string() +
      ",\"b2aItems\":" +
      info.b2a_items.to_string() +
      "}"
  }
}

///|
fn Session::snapshot(
  self : Session,
  scenario : String,
  info : SyncInfo?,
) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"scenario\":" + q(scenario))
  buf.write_string(",\"a\":" + self.state_a(scenario))
  buf.write_string(",\"b\":" + self.state_b(scenario))
  buf.write_string(",\"converged\":")
  buf.write_string(self.converged(scenario).to_string())
  buf.write_string(",\"vectorA\":" + self.vector_a(scenario))
  buf.write_string(",\"vectorB\":" + self.vector_b(scenario))
  buf.write_string(",\"sync\":" + info_json(info))
  buf.write_string("}")
  buf.to_string()
}

///|
#export_name("mooncrdtRun")
pub fn mooncrdt_run(cmd : String) -> String {
  let parts = split_bar(cmd)
  let verb = if parts.length() > 0 { parts[0] } else { "" }
  let scenario = if parts.length() > 1 { parts[1] } else { "counter" }
  match verb {
    "reset" => {
      session.reset_channel(scenario)
      session.snapshot(scenario, None)
    }
    "act" => {
      let side = if parts.length() > 2 { parts[2] } else { "a" }
      let op = if parts.length() > 3 { parts[3] } else { "" }
      let arg = join_from(parts, 4)
      session.act(scenario, side, op, arg)
      session.snapshot(scenario, None)
    }
    "sync" => {
      let mode = if parts.length() > 2 && parts[2] != "" {
        parts[2]
      } else {
        "ordered"
      }
      let info = session.sync(scenario, mode)
      session.snapshot(scenario, Some(info))
    }
    "state" => session.snapshot(scenario, None)
    _ => "{\"error\":" + q("unknown command: " + verb) + "}"
  }
}

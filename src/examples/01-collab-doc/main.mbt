///|
fn main {
  let d1 = @mooncrdt.doc("alice")
  let d2 = @mooncrdt.doc("bob")
  d1.put("note", @doc.DocValue::Str("sync"), now_ms=100UL)
  let bytes = @doc.encode_delta(d1.delta_since(d2.state_vector()))
  d2.apply_delta(@doc.decode_delta(bytes[:])) catch {
    MalformedDelta(msg) | LimitExceeded(msg) => {
      println("decode error: \{msg}")
      return
    }
  }
  let t1 = @mooncrdt.text("alice")
  let t2 = @mooncrdt.text("bob")
  t1.insert(0, "Hi")
  t2.merge(t1)
  t1.insert(2, "!")
  t2.insert(2, "?")
  t1.merge(t2)
  t2.merge(t1)
  println("01-collab-doc OK: wire=\{bytes.length()}B, text=\{t1.to_string()}")
}

///|
/// Arbitrary-precision fractional index for conflict-free sibling ordering.
/// Digits lie in `[1, 61]` (base-62 alphabet without leading zero) so a strict
/// midpoint always exists between any two distinct positions.
#derive(Eq, Compare, Hash, Debug)
pub struct FracPos {
  digits : Array[Int32]
}

///|
const FRAC_BASE : Int32 = 62

///|
/// Default midpoint position for the first sibling under a parent.
pub fn FracPos::initial() -> FracPos {
  { digits: [31], }
}

///|
/// Construct a fractional position from raw digits (clamped to valid range).
pub fn FracPos::from_digits(digits : Array[Int32]) -> FracPos {
  let out : Array[Int32] = []
  for d in digits {
    let c = if d < 0 { 0 } else if d >= FRAC_BASE { FRAC_BASE - 1 } else { d }
    out.push(c)
  }
  if out.length() == 0 {
    out.push(31)
  }
  { digits: out, }
}

///|
/// Generate a fractional position strictly between `left` and `right`.
/// Optional `tie` bytes/string can be appended to keep concurrent inserts distinct.
pub fn FracPos::between(
  left : FracPos?,
  right : FracPos?,
  tie~ : String = "",
) -> FracPos {
  let l = match left {
    Some(p) => p.digits
    None => []
  }
  let r = match right {
    Some(p) => p.digits
    None => []
  }
  let max_len = if l.length() > r.length() { l.length() } else { r.length() }
  let out : Array[Int32] = []
  let mut i = 0
  while i <= max_len {
    let ld = if i < l.length() { l[i] } else { 0 }
    let rd = match right {
      Some(_) => if i < r.length() { r[i] } else { FRAC_BASE }
      None => FRAC_BASE
    }
    if rd - ld > 1 {
      out.push(ld + (rd - ld) / 2)
      break
    } else {
      out.push(ld)
      i = i + 1
    }
  }
  if tie != "" {
    let mut h = 0
    for ch in tie {
      h = (h * 31 + ch.to_int()) % (FRAC_BASE - 1)
    }
    out.push(h + 1)
  }
  { digits: out, }
}

///|
/// Render the fractional position as a sortable ASCII base-62 key string.
pub fn FracPos::to_string(self : FracPos) -> String {
  let alpha = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
  let chars = alpha.to_array()
  let buf = StringBuilder()
  for d in self.digits {
    let idx = if d < 0 { 0 } else if d >= FRAC_BASE { FRAC_BASE - 1 } else { d }
    buf.write_char(chars[idx])
  }
  buf.to_string()
}

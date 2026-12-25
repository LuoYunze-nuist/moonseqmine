///|
/// Reverse greedy matching without constraints bounds every legal path from
/// above. Do not use the greedy path itself as a constrained witness.
fn latest_positions(
  seq : Array[Array[Int32]],
  p : Pattern,
  budget : WorkBudget,
) -> Array[Int32] raise MiningError {
  let size = p.itemsets.length()
  let latest = Array::make(size, 0)
  let mut pos = seq.length() - 1
  for i = size - 1; i >= 0; i = i - 1 {
    // Depth zero is checked by the forward walk. When the only remaining
    // positions are forced, the length bound is already tight.
    if i > 0 {
      while pos > i {
        budget.tick()
        if contains_itemset(seq[pos], p.itemsets[i]) {
          break
        }
        pos -= 1
      }
    }
    latest[i] = pos
    pos -= 1
  }
  latest
}

///|
/// Return true only when this entire suffix had no result because the
/// span was exhausted. A later parent (with the SAME first position) can
/// then find no completion either: its search starts later, and our scan
/// reached the span boundary without being stopped by the incoming gap.
fn collect_witnesses(
  seq : Array[Array[Int32]],
  p : Pattern,
  sid : Int32,
  c : Constraints,
  latest : Array[Int32],
  dead : Array[(Int32, Int32)],
  positions : Array[Int32],
  out : Array[Witness],
  max_witnesses : Int32,
  budget : WorkBudget,
) -> Bool raise MiningError {
  let depth = positions.length()
  if depth == p.itemsets.length() {
    if out.length() >= max_witnesses {
      raise Resource("witness limit exceeded")
    }
    out.push({ sequence_id: sid, positions: positions.copy(), })
    return false
  }
  let last = if positions.is_empty() { -1 } else { positions[depth - 1] }
  let first = if positions.is_empty() { -1 } else { positions[0] }
  // Cache only unconditional failures. A mismatch or an unreachable
  // outgoing gap is independent of the embedding's first position.
  let initial = out.length()
  let mut pos = last + 1
  while pos <= latest[depth] {
    let (lo, hi) = dead[depth]
    if lo <= pos && pos <= hi {
      pos = hi + 1
      continue
    }
    budget.tick()
    if last >= 0 && c.max_gap is Some(gap) && pos - last - 1 > gap {
      break
    }
    if first >= 0 && c.max_span is Some(span) && pos - first > span {
      return out.length() == initial
    }
    let before = out.length()
    if contains_itemset(seq[pos], p.itemsets[depth]) {
      positions.push(pos)
      let span_cut = collect_witnesses(
        seq, p, sid, c, latest, dead, positions, out, max_witnesses, budget,
      )
      let _ = positions.pop()
      if span_cut {
        // Only the outer loop can move the span window. Never cache a
        // failure due to this window or discard another successful path.
        if depth != 0 {
          return out.length() == initial
        }
        pos += 1
        continue
      }
    }
    if out.length() == before {
      dead[depth] = if hi + 1 == pos {
        (lo, pos)
      } else if lo == pos + 1 {
        (pos, hi)
      } else {
        (pos, pos)
      }
    }
    pos += 1
  }
  false
}

///|
/// Enumerate complete evidence or raise; never silently return truncated evidence.
/// Patterns are limited to 64 itemsets to bound recursive stack depth.
pub fn witnesses(
  db : Database,
  p : Pattern,
  constraints~ : Constraints = constraints(),
  max_witnesses~ : Int32 = 10000,
  max_steps~ : Int32 = 10000000,
) -> Array[Witness] raise MiningError {
  validate_database(db)
  validate_pattern(p)
  validate_constraints(constraints)
  check_step_limit(max_steps)
  if p.itemsets.length() > 64 {
    raise Invalid("witness pattern exceeds 64 itemsets")
  }
  if max_witnesses < 1 {
    raise Invalid("max_witnesses must be positive")
  }
  let out = []
  let budget = WorkBudget::{ steps: 0, limit: max_steps, }
  for sid = 0; sid < db.sequences.length(); sid = sid + 1 {
    let seq = db.sequences[sid]
    if seq.length() < p.itemsets.length() ||
      (constraints.max_span is Some(span) && span < p.itemsets.length() - 1) {
      continue
    }
    let latest = latest_positions(seq, p, budget)
    let _ = collect_witnesses(
      seq,
      p,
      sid,
      constraints,
      latest,
      Array::make(p.itemsets.length(), (0, -1)),
      [],
      out,
      max_witnesses,
      budget,
    )
  }
  out
}

///|
/// Validate externally stored evidence, including its gap/span contract.
/// This iterative check has no 64-itemset enumeration limit.
pub fn verify_witness(
  db : Database,
  p : Pattern,
  witness : Witness,
  constraints~ : Constraints = constraints(),
) -> Bool raise MiningError {
  validate_database(db)
  validate_pattern(p)
  validate_constraints(constraints)
  if witness.sequence_id < 0 || witness.sequence_id >= db.sequences.length() {
    return false
  }
  if witness.positions.length() != p.itemsets.length() {
    return false
  }
  let seq = db.sequences[witness.sequence_id]
  let mut last = -1
  let mut first = -1
  for i = 0; i < witness.positions.length(); i = i + 1 {
    let pos = witness.positions[i]
    if pos <= last || pos >= seq.length() {
      return false
    }
    if !position_allowed(first, last, pos, constraints) {
      return false
    }
    if !contains_itemset(seq[pos], p.itemsets[i]) {
      return false
    }
    if first < 0 {
      first = pos
    }
    last = pos
  }
  true
}

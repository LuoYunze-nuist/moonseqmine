///|
/// Sorted subset test; no allocations and no dependence on label magnitudes.
fn contains_itemset(haystack : Array[Int32], needle : Array[Int32]) -> Bool {
  let mut i = 0
  let mut j = 0
  while i < haystack.length() && j < needle.length() {
    if haystack[i] < needle[j] {
      i += 1
    } else if haystack[i] == needle[j] {
      i += 1
      j += 1
    } else {
      return false
    }
  }
  j == needle.length()
}

///|
/// Subsequence order with itemset inclusion; no positional constraints.
pub fn is_subpattern(
  small : Pattern,
  large : Pattern,
) -> Bool raise MiningError {
  validate_pattern(small)
  validate_pattern(large)
  let mut cursor = 0
  for event in large.itemsets {
    if contains_itemset(event, small.itemsets[cursor]) {
      cursor += 1
      if cursor == small.itemsets.length() {
        return true
      }
    }
  }
  false
}

///|
priv struct WorkBudget {
  mut steps : Int32
  limit : Int32
}

///|
fn WorkBudget::tick(self : WorkBudget) -> Unit raise MiningError {
  if self.steps >= self.limit {
    raise Resource("work budget exceeded")
  }
  self.steps += 1
}

///|
fn check_step_limit(n : Int32) -> Unit raise MiningError {
  if n < 1 {
    raise Invalid("max_steps must be positive")
  }
}

///|
fn position_allowed(
  first : Int32,
  last : Int32,
  pos : Int32,
  c : Constraints,
) -> Bool {
  if last < 0 {
    return true
  }
  if c.max_gap is Some(gap) && pos - last - 1 > gap {
    return false
  }
  if c.max_span is Some(span) && pos - first > span {
    return false
  }
  true
}

///|
/// Only the unconstrained existence query can commit to the first match.
fn sequence_matches(
  seq : Array[Array[Int32]],
  p : Pattern,
  c : Constraints,
  budget : WorkBudget,
) -> Bool raise MiningError {
  if seq.length() < p.itemsets.length() ||
    (c.max_span is Some(span) && span < p.itemsets.length() - 1) {
    return false
  }
  // No skipped positions can exceed the spare events in this record.
  let slack = seq.length() - p.itemsets.length()
  let gap_binds = c.max_gap is Some(gap) && gap < slack
  let span_binds = c.max_span is Some(span) && span < seq.length() - 1
  if !gap_binds && !span_binds {
    let mut depth = 0
    for event in seq {
      budget.tick()
      if contains_itemset(event, p.itemsets[depth]) {
        depth += 1
        if depth == p.itemsets.length() {
          return true
        }
      }
    }
    return false
  }
  // Scan the matching grid by skipped-event count, not by pattern row.
  // On diagonal d the candidate for depth i is at d+i. Its predecessor's
  // cell on this same diagonal is d+i-1, so the latest known predecessor
  // ends strictly earlier. Later ends also have nondecreasing starts and
  // dominate earlier ends under both bounds. Stop at the first full path.
  let frontier : Array[(Int32, Int32)] = []
  let mut active = [0]
  let mut next : Array[Int32] = []
  for d = 0; d <= slack; d = d + 1 {
    let mut cursor = 0
    let mut depth = 0
    while true {
      if cursor < active.length() && active[cursor] == depth {
        cursor += 1
      }
      let pos = d + depth
      let (first, last) = if depth == 0 {
        (-1, -1)
      } else {
        frontier[depth - 1]
      }
      budget.tick()
      // An expired predecessor stays expired until a new match at the
      // preceding depth reactivates this depth. Skip such gaps entirely.
      if position_allowed(first, last, pos, c) {
        next.push(depth)
        if contains_itemset(seq[pos], p.itemsets[depth]) {
          if depth + 1 == p.itemsets.length() {
            return true
          }
          let state = (if first < 0 { pos } else { first }, pos)
          if depth == frontier.length() {
            frontier.push(state)
          } else {
            frontier[depth] = state
          }
          depth += 1
          continue
        }
      }
      if cursor == active.length() {
        break
      }
      depth = active[cursor]
    }
    active.clear()
    let previous = active
    active = next
    next = previous
  }
  false
}

///|
/// Sorted sequence IDs. Each input record contributes at most once.
pub fn supporting_ids(
  db : Database,
  p : Pattern,
  constraints~ : Constraints = constraints(),
  max_steps~ : Int32 = 10000000,
) -> Array[Int32] raise MiningError {
  validate_database(db)
  validate_pattern(p)
  validate_constraints(constraints)
  check_step_limit(max_steps)
  let budget = WorkBudget::{ steps: 0, limit: max_steps, }
  let out = []
  for sid = 0; sid < db.sequences.length(); sid = sid + 1 {
    if sequence_matches(db.sequences[sid], p, constraints, budget) {
      out.push(sid)
    }
  }
  out
}

///|
pub fn support(
  db : Database,
  p : Pattern,
  constraints~ : Constraints = constraints(),
  max_steps~ : Int32 = 10000000,
) -> Int32 raise MiningError {
  supporting_ids(db, p, constraints~, max_steps~).length()
}

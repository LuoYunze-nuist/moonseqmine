///|
/// Work counters describe projection operations, not validation or wall time.
#derive(Eq, Debug)
pub(all) struct MiningStats {
  steps : Int32
  generated_states : Int32
  emitted_patterns : Int32
}

///|
pub extend MiningStats with Eq::{equal, not_equal}

///|
pub extend MiningStats with @debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) struct MiningResult {
  patterns : Array[FrequentPattern]
  stats : MiningStats
}

///|
pub extend MiningResult with Eq::{equal, not_equal}

///|
pub extend MiningResult with @debug.Debug::{to_repr}

///|
priv struct ProjectionBudget {
  work : WorkBudget
  mut states : Int32
  options : Options
}

///|
fn ProjectionBudget::state(self : ProjectionBudget) -> Unit raise MiningError {
  if self.states >= self.options.max_states {
    raise Resource("projection state budget exceeded")
  }
  self.states += 1
}

// Each state is (sequence ID, first itemset position, last itemset position).
// Retain the latest feasible start for each end.

///|
fn extend_projection(
  db : Database,
  prefix : Pattern,
  states : Array[(Int32, Int32, Int32)],
  same_event : Bool,
  c : Constraints,
  budget : ProjectionBudget,
) -> Map[Int32, Array[(Int32, Int32, Int32)]] raise MiningError {
  let out : Map[Int32, Array[(Int32, Int32, Int32)]] = Map([])
  let last_item = if prefix.itemsets.is_empty() {
    -1
  } else {
    let last = prefix.itemsets[prefix.itemsets.length() - 1]
    last[last.length() - 1]
  }
  // Each list is ordered by (sid, end), with nondecreasing starts per sid.
  // An S-extension at pos only needs the latest end < pos: it minimizes both
  // the gap and the span. Its segment includes the next end, not the position
  // after it. I-extensions still examine every end and preserve this order.
  for i, state in states {
    let (sid, first, last) = state
    let seq = db.sequences[sid]
    if same_event {
      if last < 0 {
        continue
      }
      for item in seq[last] {
        budget.work.tick()
        if item <= last_item {
          continue
        }
        budget.state()
        let entries = out.get_or_init(item, fn() { [] })
        entries.push(state)
      }
    } else {
      let stop = if i + 1 < states.length() && states[i + 1].0 == sid {
        states[i + 1].2 + 1
      } else {
        seq.length()
      }
      for pos = last + 1; pos < stop; pos = pos + 1 {
        budget.work.tick()
        if !position_allowed(first, last, pos, c) {
          break
        }
        let start = if first < 0 { pos } else { first }
        for item in seq[pos] {
          budget.work.tick()
          budget.state()
          let entries = out.get_or_init(item, fn() { [] })
          entries.push((sid, start, pos))
        }
      }
    }
  }
  out
}

///|
fn projection_support(states : Array[(Int32, Int32, Int32)]) -> Int32 {
  let ids : Map[Int32, Unit] = Map([])
  for state in states {
    ids[state.0] = ()
  }
  ids.length()
}

///|
fn grow_prefix(
  db : Database,
  prefix : Pattern,
  states : Array[(Int32, Int32, Int32)],
  depth : Int32,
  c : Constraints,
  budget : ProjectionBudget,
  out : Array[FrequentPattern],
) -> Unit raise MiningError {
  if depth >= budget.options.max_items {
    return
  }
  // I then S, sorted IDs, yields a deterministic traversal independent of maps.
  for same_event in [true, false] {
    if same_event && prefix.itemsets.is_empty() {
      continue
    }
    let projections = extend_projection(
      db, prefix, states, same_event, c, budget,
    )
    let keys : Array[Int32] = []
    for key, _ in projections {
      keys.push(key)
    }
    keys.sort()
    for item in keys {
      let next_states = projections[item]
      let itemsets = prefix.itemsets.map(fn(event) { event.copy() })
      if same_event {
        itemsets[itemsets.length() - 1].push(item)
      } else {
        itemsets.push([item])
      }
      let next = Pattern::{ itemsets, }
      let count = projection_support(next_states)
      if count < budget.options.min_support {
        continue
      }
      if out.length() >= budget.options.max_patterns {
        raise Resource("pattern result budget exceeded")
      }
      // Output arrays do not alias the prefix used to grow descendants.
      out.push({
        pattern: { itemsets: itemsets.map(fn(event) { event.copy() }), },
        support: count,
      })
      grow_prefix(db, next, next_states, depth + 1, c, budget, out)
    }
  }
}

///|
// The worst retained record is at the root of this max-heap. The key
// is immutable during the search: descendants copy every prefix itemset.
#derive(Eq)
priv struct RankedPattern {
  key : String
  record : FrequentPattern
}

///|
impl Compare for RankedPattern with fn compare(self, other) {
  let order = other.record.support.compare(self.record.support)
  if order != 0 {
    order
  } else {
    self.key.compare(other.key)
  }
}

///|
// Support cannot increase. At equal support, keys use length then lexical
// order. Even the shortest I/S extension appends a separator and a digit;
// ",0" is a lower bound, not an actual I-extension of a nonnegative ID.
fn RankedPattern::can_extend_before(
  self : RankedPattern,
  cutoff : RankedPattern,
  same_event : Bool,
) -> Bool {
  if self.record.support != cutoff.record.support {
    return self.record.support > cutoff.record.support
  }
  let suffix = if same_event { ",0" } else { ";0" }
  self.key + suffix < cutoff.key
}

///|
fn insert_top_k(
  results : @priority_queue.PriorityQueue[RankedPattern],
  record : FrequentPattern,
  k : Int32,
) -> RankedPattern? {
  let candidate = RankedPattern::{ key: pattern_key(record.pattern), record, }
  if results.length() == k && results.peek() is Some(worst) {
    if candidate >= worst {
      return None
    }
    let _ = results.pop()
  }
  results.push(candidate)
  Some(candidate)
}

///|
fn grow_top_k(
  db : Database,
  prefix : RankedPattern,
  states : Array[(Int32, Int32, Int32)],
  depth : Int32,
  budget : ProjectionBudget,
  k : Int32,
  results : @priority_queue.PriorityQueue[RankedPattern],
) -> Unit raise MiningError {
  if depth >= budget.options.max_items {
    return
  }
  // Recheck before each projection: I-extensions can tighten the S cutoff.
  for same_event in [true, false] {
    if results.length() == k &&
      results.peek() is Some(worst) &&
      !prefix.can_extend_before(worst, same_event) {
      continue
    }
    let projections = extend_projection(
      db,
      prefix.record.pattern,
      states,
      same_event,
      constraints(),
      budget,
    )
    let keys : Array[Int32] = []
    for key, _ in projections {
      keys.push(key)
    }
    keys.sort()
    for item in keys {
      let next_states = projections[item]
      let count = projection_support(next_states)
      if results.length() == k &&
        results.peek() is Some(worst) &&
        count < worst.record.support {
        continue
      }
      let itemsets = prefix.record.pattern.itemsets.map(fn(event) {
        event.copy()
      })
      if same_event {
        itemsets[itemsets.length() - 1].push(item)
      } else {
        itemsets.push([item])
      }
      let record = FrequentPattern::{ pattern: { itemsets, }, support: count, }
      if insert_top_k(results, record, k) is Some(next) {
        grow_top_k(db, next, next_states, depth + 1, budget, k, results)
      }
    }
  }
}

///|
/// Return at most `k` of the best unconstrained sequence patterns within
/// the `max_items`-bounded pattern family, ordered by descending sequence support
/// and then by structural key (shorter first, then lexical). An extension
/// cannot gain support or shorten its key, so the search skips branches
/// that cannot beat the kth result. Reaching `max_items` is a normal search
/// boundary; `max_states` and `max_steps` are hard failure limits.
pub fn top_k(
  db : Database,
  k : Int32,
  max_items~ : Int32 = 8,
  max_states~ : Int32 = 1000000,
  max_steps~ : Int32 = 10000000,
) -> Array[FrequentPattern] raise MiningError {
  validate_database(db)
  if k < 1 {
    raise Invalid("top_k must be positive")
  }
  let mining_options = options(
    1,
    max_items~,
    max_patterns=2147483647,
    max_states~,
    max_steps~,
  )
  validate_options(mining_options)
  let step_limit = max_steps
  let budget = ProjectionBudget::{
    work: WorkBudget::{ steps: 0, limit: step_limit, },
    states: 0,
    options: mining_options,
  }
  let initial = []
  for sid = 0; sid < db.sequences.length(); sid = sid + 1 {
    budget.state()
    initial.push((sid, -1, -1))
  }
  let results : @priority_queue.PriorityQueue[RankedPattern] = @priority_queue.PriorityQueue([],
  )
  // Rank all singletons before descending. Every descendant ranks strictly
  // after its prefix, so only retained roots can contribute to the final K.
  let roots = extend_projection(
    db,
    { itemsets: [], },
    initial,
    false,
    constraints(),
    budget,
  )
  for item, states in roots {
    let record = FrequentPattern::{
      pattern: { itemsets: [[item]], },
      support: projection_support(states),
    }
    ignore(insert_top_k(results, record, k))
  }
  if max_items > 1 {
    // Snapshot the heap before descendants can replace any of these roots.
    let seeds = results.to_array()
    seeds.rev_in_place()
    for seed in seeds {
      let item = seed.record.pattern.itemsets[0][0]
      grow_top_k(db, seed, roots[item], 1, budget, k, results)
    }
  }
  let ranked = results.to_array()
  ranked.rev_in_place()
  ranked.map(fn(entry) { entry.record })
}

///|
/// Prefix-projected frequent discovery, including both itemset and sequence growth.
/// max_items bounds the declared pattern family. All budgets are hard failures.
pub fn mine_with_stats(
  db : Database,
  options : Options,
  constraints~ : Constraints = constraints(),
) -> MiningResult raise MiningError {
  validate_database(db)
  validate_options(options)
  validate_constraints(constraints)
  let out : Array[FrequentPattern] = []
  let budget = ProjectionBudget::{
    work: { steps: 0, limit: options.max_steps, },
    states: 0,
    options,
  }
  if options.min_support > db.sequences.length() {
    return {
      patterns: out,
      stats: { steps: 0, generated_states: 0, emitted_patterns: 0, },
    }
  }
  let initial = []
  for sid = 0; sid < db.sequences.length(); sid = sid + 1 {
    budget.state()
    initial.push((sid, -1, -1))
  }
  grow_prefix(db, { itemsets: [], }, initial, 0, constraints, budget, out)
  {
    patterns: out,
    stats: {
      steps: budget.work.steps,
      generated_states: budget.states,
      emitted_patterns: out.length(),
    },
  }
}

///|
pub fn mine(
  db : Database,
  options : Options,
  constraints~ : Constraints = constraints(),
) -> Array[FrequentPattern] raise MiningError {
  mine_with_stats(db, options, constraints~).patterns
}

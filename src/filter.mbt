///|
/// Copy nested itemsets so callers can mutate results independently of inputs.
fn postprocess_copy_pattern(p : Pattern) -> Pattern {
  { itemsets: p.itemsets.map(fn(items) { items.copy() }), }
}

///|
/// Validate the entire supplied family and collapse identical support records.
/// Conflicting duplicates are invalid even when that pattern would be removed.
fn postprocess_family(
  patterns : Array[FrequentPattern],
) -> Array[FrequentPattern] raise MiningError {
  // Nonnegative decimal IDs and distinct item / event separators make
  // the structural key injective once the pattern has been validated.
  let unique : Map[String, FrequentPattern] = Map([])
  let keys : Array[String] = []
  for record in patterns {
    validate_pattern(record.pattern)
    if record.support < 1 {
      raise Invalid("pattern support must be positive")
    }
    let key = pattern_key(record.pattern)
    if unique.get(key) is Some(previous) {
      if previous.support != record.support {
        raise Invalid("identical patterns have conflicting support")
      }
    } else {
      keys.push(key)
      unique[key] = {
        pattern: postprocess_copy_pattern(record.pattern),
        support: record.support,
      }
    }
  }
  keys.sort()
  keys.map(fn(key) { unique[key] })
}

///|
fn postprocess_select(
  family : Array[FrequentPattern],
  same_support~ : Bool,
  coverage~ : Array[Array[Int32]] = [],
) -> Array[FrequentPattern] raise MiningError {
  let widths = family.map(fn(record) { item_count(record.pattern) })
  let indices = Array::makei(family.length(), fn(i) { i })
  indices.sort_by(fn(i, j) { widths[j].compare(widths[i]) })
  let result : Array[FrequentPattern] = []
  for i, candidate in family {
    let mut removed = false
    for j in indices {
      if widths[j] <= widths[i] {
        break
      }
      let other = family[j]
      if (!same_support || candidate.support == other.support) &&
        (coverage.is_empty() || coverage[i] == coverage[j]) &&
        is_subpattern(candidate.pattern, other.pattern) {
        removed = true
        break
      }
    }
    if !removed {
      result.push(candidate)
    }
  }
  result
}

///|
/// Closed relative ONLY to the supplied, possibly bounded pattern family.
/// Remove a pattern if a strict superpattern in that family has equal support.
/// Identical records are deduplicated; results are sorted by pattern_key and
/// contain independent copies of every itemset. No database is consulted.
/// Supplied supports need not be antimonotone: max_gap constraints can break
/// that property for arbitrary subpatterns. This is not constrained closure.
pub fn closed_patterns(
  patterns : Array[FrequentPattern],
) -> Array[FrequentPattern] raise MiningError {
  postprocess_select(postprocess_family(patterns), same_support=true)
}

///|
/// Keep a pattern unless a strict superpattern in the supplied family covers
/// exactly the same sequence IDs. Recheck every supplied count using the
/// same constraints. The step budget applies separately to each index query.
pub fn closed_patterns_by_ids(
  db : Database,
  patterns : Array[FrequentPattern],
  constraints~ : Constraints = constraints(),
  max_steps~ : Int32 = 10000000,
) -> Array[FrequentPattern] raise MiningError {
  validate_constraints(constraints)
  check_step_limit(max_steps)
  let family = postprocess_family(patterns)
  let index = support_index(db)
  let coverage = []
  for record in family {
    let ids = index.query_ids(record.pattern, constraints~, max_steps~)
    if ids.length() != record.support {
      raise Invalid(
        "supplied support differs from database support under these constraints",
      )
    }
    coverage.push(ids)
  }
  postprocess_select(family, same_support=true, coverage~)
}

///|
/// Maximal relative ONLY to the supplied, possibly bounded pattern family.
/// Remove a pattern if any strict superpattern occurs in that family.
/// Validation, deduplication, ordering and copy semantics match closed_patterns.
pub fn maximal_patterns(
  patterns : Array[FrequentPattern],
) -> Array[FrequentPattern] raise MiningError {
  postprocess_select(postprocess_family(patterns), same_support=false)
}

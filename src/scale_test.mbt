///|
test "a forced long embedding and its neighbors fit the feasible position budget" {
  let n = 5000
  let p = @moonseqmine.pattern(Array::make(n, [1]))
  for extra in [0, 1] {
    let events = Array::make(n + extra, [1])
    let db = @moonseqmine.database([events])
    let c = @moonseqmine.constraints(max_gap=0, max_span=n - 1)
    let limit = n * (extra + 1)
    assert_eq(@moonseqmine.support(db, p, constraints=c, max_steps=limit), 1)
    assert_eq(
      @moonseqmine.support_index(db).query_ids(
        p,
        constraints=c,
        max_steps=limit,
      ),
      [0],
    )
    events[n / 2] = [2]
    let other = @moonseqmine.database([events])
    assert_eq(
      @moonseqmine.supporting_ids(other, p, constraints=c, max_steps=limit),
      [],
    )
  }
}

///|
test "long dead prefixes do not exhaust the budget for late witnesses under a span bound" {
  let n = 7000
  let db = @moonseqmine.database([Array::make(n, [1]) + [[2]]])
  let p = @moonseqmine.pattern([[1], [2]])
  let c = @moonseqmine.constraints(max_span=n / 2)
  let found = @moonseqmine.witnesses(db, p, constraints=c)
  assert_eq(found.length(), n / 2)
  for i, w in found {
    assert_eq(w.positions, [n / 2 + i, n])
  }
}

///|
test "a redundant span cannot multiply the work of proving a dead suffix" {
  let n = 6000
  let db = @moonseqmine.database([
    Array::make(n, [1]) + Array::make(101, [9]) + [[2]],
  ])
  let p = @moonseqmine.pattern([[1], [1], [2]])
  for
    c in [
      @moonseqmine.constraints(max_gap=100),
      @moonseqmine.constraints(max_gap=100, max_span=2147483647),
    ] {
    assert_eq(@moonseqmine.witnesses(db, p, constraints=c, max_steps=10 * n), [])
  }
}

///|
test "late high supports replace only the worst cutoff ties in a wide family" {
  let db = @moonseqmine.database([
    [Array::makei(1200, fn(i) { i })],
    [Array::makei(300, fn(i) { 900 + i })],
  ])
  let ranked = @moonseqmine.top_k(
    db,
    600,
    max_items=1,
    max_states=1502,
    max_steps=1502,
  )
  assert_eq(ranked.length(), 600)
  for i, item in ranked {
    assert_eq(item.support, if i < 300 { 2 } else { 1 })
    assert_eq(item.pattern.itemsets, [[if i < 300 { 900 + i } else { i - 300 }]])
  }
  let all = @moonseqmine.top_k(db, 2147483647, max_items=1)
  assert_eq(all.length(), 1200)
  let family = all + ranked
  let closed = @moonseqmine.closed_patterns(family)
  assert_eq(closed.length(), 1200)
  for i, item in closed {
    assert_eq(item.pattern.itemsets, [[i]])
  }
  assert_eq(@moonseqmine.maximal_patterns(family), closed)
  assert_eq(@moonseqmine.closed_patterns_by_ids(db, family), closed)
  assert_eq(@moonseqmine.sequential_rules(db, family), [])
  closed[0].pattern.itemsets[0][0] = 99
  assert_eq(ranked[300].pattern.itemsets, [[0]])
  assert_eq(all[300].pattern.itemsets, [[0]])
  assert_eq(db.sequences[0][0][0], 0)
}

///|
test "span cuts stay local to a start and a usable suffix remains shareable" {
  let db = @moonseqmine.database([[[1], [1], [1], [2], [2], [3], [3]]])
  let p = @moonseqmine.pattern([[1], [1], [2], [3]])
  let c = @moonseqmine.constraints(max_gap=1, max_span=4)
  let found = @moonseqmine.witnesses(db, p, constraints=c)
  assert_eq(found.map(fn(w) { w.positions }), [[1, 2, 3, 5], [1, 2, 4, 5]])
  assert_eq(@moonseqmine.support(db, p, constraints=c), 1)
}

///|
test "an early constrained match does not enumerate later starts, but still costs one step per itemset" {
  let p = @moonseqmine.pattern(Array::make(5000, [1]))
  let db = @moonseqmine.database([Array::make(11000, [1])])
  let c = @moonseqmine.constraints(max_gap=0)
  assert_eq(@moonseqmine.support(db, p, constraints=c, max_steps=5000), 1)
  let ix = @moonseqmine.support_index(db)
  let short = try {
    ignore(ix.query_ids(p, constraints=c, max_steps=4999))
    false
  } catch {
    @moonseqmine.Resource(_) => true
    _ => false
  }
  assert_true(short)
  assert_eq(ix.query_ids(p, constraints=c, max_steps=5000), [0])
}

///|
test "sparse frontiers expire and reactivate after a long incompatible run" {
  let tail = Array::makei(200, fn(i) { [i] })
  let row = Array::makei(199, fn(i) { [i] }) + Array::make(5000, [999])
  let p = @moonseqmine.pattern(tail)
  let db = @moonseqmine.database([row, row + tail])
  let c = @moonseqmine.constraints(max_gap=1, max_span=202)
  assert_eq(
    @moonseqmine.supporting_ids(db, p, constraints=c, max_steps=15000),
    [1],
  )
}

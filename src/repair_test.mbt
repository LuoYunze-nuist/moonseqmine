///|
test "witnesses skip impossible suffixes after the sole final event" {
  let p = @moonseqmine.pattern([[1], [1], [1], [1], [1], [1], [1], [2]])
  for n in [31, 32, 64] {
    let events = Array::make(n, [1])
    events[7] = [2]
    let db = @moonseqmine.database([events])
    let found = @moonseqmine.witnesses(db, p)
    assert_eq(found.length(), 1)
    assert_eq(found[0].positions, [0, 1, 2, 3, 4, 5, 6, 7])
    assert_true(@moonseqmine.verify_witness(db, p, found[0]))
    assert_eq(@moonseqmine.witnesses(db, p, max_steps=2 * n), found)
  }
}

///|
test "short records and a full length repeated pattern need no combinatorial search" {
  let events = Array::make(24, [1])
  let db = @moonseqmine.database([events])
  let longer = @moonseqmine.pattern(Array::make(25, [1]))
  assert_eq(@moonseqmine.witnesses(db, longer), [])
  let p = @moonseqmine.pattern(events)
  assert_eq(@moonseqmine.witnesses(db, p).length(), 1)
  assert_eq(
    @moonseqmine.witnesses(
      db,
      p,
      constraints=@moonseqmine.constraints(max_span=22),
    ),
    [],
  )
}

///|
test "default support, index, mining and rules handle 400 repeated events" {
  let db = @moonseqmine.database([Array::make(400, [1])])
  let p = @moonseqmine.pattern([[1], [1], [1]])
  assert_eq(@moonseqmine.support(db, p), 1)
  assert_eq(@moonseqmine.support_index(db).query_ids(p, max_steps=3), [0])
  let rules = @moonseqmine.sequential_rules(db, [{ pattern: p, support: 1, }])
  assert_eq(rules.length(), 2)
  for r in rules {
    assert_eq(r.confidence, 1.0)
    assert_eq(r.lift, 1.0)
  }
  let all = @moonseqmine.mine(db, @moonseqmine.options(1, max_items=3))
  assert_eq(all.length(), 3)
  assert_eq(@moonseqmine.top_k(db, 3, max_items=3), all)
  assert_eq(@moonseqmine.sequential_rules(db, all).length(), 3)
}

///|
test "canonical structural helpers require construction or validation" {
  let malformed : @moonseqmine.Pattern = { itemsets: [[2, 1, 2]], }
  let rejected = try {
    @moonseqmine.validate_pattern(malformed)
    false
  } catch {
    @moonseqmine.Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
  let p = @moonseqmine.pattern(malformed.itemsets)
  assert_eq(@moonseqmine.pattern_key(p), "1,2")
  assert_eq(@moonseqmine.item_count(p), 2L)
}

///|
test "external evidence longer than the recursive enumeration limit is verifiable" {
  let events = Array::makei(65, fn(i) { [i] })
  let p = @moonseqmine.pattern(events)
  let db = @moonseqmine.database([events])
  assert_eq(@moonseqmine.support(db, p), 1)
  assert_true(
    @moonseqmine.verify_witness(db, p, {
      sequence_id: 0,
      positions: Array::makei(65, fn(i) { i }),
    }),
  )
  let rejected = try {
    ignore(@moonseqmine.witnesses(db, p))
    false
  } catch {
    @moonseqmine.Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "a rejected late gap must not expand every repeated prefix" {
  let events = Array::make(69, [1])
  events[66] = [9]
  events[67] = [9]
  events[68] = [2]
  let p = @moonseqmine.pattern(Array::make(24, [1]) + [[2]])
  let db = @moonseqmine.database([events])
  let c = @moonseqmine.constraints(max_gap=1)
  assert_eq(@moonseqmine.witnesses(db, p, constraints=c), [])
  assert_eq(@moonseqmine.support(db, p, constraints=c), 0)
}

///|
test "a permissive span cannot turn repeated events into cubic support work" {
  let db = @moonseqmine.database([Array::make(400, [1])])
  let p = @moonseqmine.pattern([[1], [1], [1]])
  let c = @moonseqmine.constraints(max_span=398)
  assert_eq(@moonseqmine.support(db, p, constraints=c), 1)
  assert_eq(@moonseqmine.support_index(db).query_ids(p, constraints=c), [0])
  assert_eq(
    @moonseqmine.mine(db, @moonseqmine.options(1, max_items=3), constraints=c).length(),
    3,
  )
}

///|
test "rule budgets apply to each query and invalid limits fail even on empty input" {
  let db = @moonseqmine.database([Array::make(400, [1])])
  let p = @moonseqmine.pattern([[1], [1], [1]])
  let records : Array[@moonseqmine.FrequentPattern] = [
    { pattern: p, support: 1, },
  ]
  assert_eq(@moonseqmine.sequential_rules(db, records, max_steps=3).length(), 2)
  let exhausted = try {
    ignore(@moonseqmine.sequential_rules(db, records, max_steps=2))
    false
  } catch {
    @moonseqmine.Resource(_) => true
    _ => false
  }
  assert_true(exhausted)
  let invalid = try {
    ignore(@moonseqmine.sequential_rules(db, [], max_steps=0))
    false
  } catch {
    @moonseqmine.Invalid(_) => true
    _ => false
  }
  assert_true(invalid)
}

///|
test "prefix and suffix queries enforce the rules budget independently" {
  let p = @moonseqmine.pattern([[1], [2]])
  let family : Array[@moonseqmine.FrequentPattern] = [
    { pattern: p, support: 1, },
  ]
  for x in [1, 2] {
    let db = @moonseqmine.database([[[1], [2]], [[x]], [[x]]])
    assert_eq(@moonseqmine.support_index(db).query_support(p, max_steps=2), 1)
    let rejected = try {
      ignore(@moonseqmine.sequential_rules(db, family, max_steps=2))
      false
    } catch {
      @moonseqmine.Resource(_) => true
      _ => false
    }
    assert_true(rejected)
    assert_eq(
      @moonseqmine.sequential_rules(db, family, max_steps=4).length(),
      1,
    )
  }
}

///|
test "witness work and result caps remain strict after pruning" {
  let db = @moonseqmine.database([[[1], [1], [1]]])
  let p = @moonseqmine.pattern([[1], [1]])
  let ws = @moonseqmine.witnesses(db, p, max_witnesses=3)
  assert_eq(ws.map(fn(w) { w.positions }), [[0, 1], [0, 2], [1, 2]])
  for limits in [(2, 100), (3, 1)] {
    let exhausted = try {
      ignore(
        @moonseqmine.witnesses(
          db,
          p,
          max_witnesses=limits.0,
          max_steps=limits.1,
        ),
      )
      false
    } catch {
      @moonseqmine.Resource(_) => true
      _ => false
    }
    assert_true(exhausted)
  }
  assert_eq(
    @moonseqmine.witnesses(
      @moonseqmine.database([[[1]]]),
      @moonseqmine.pattern([[1]]),
      max_steps=1,
    ).length(),
    1,
  )
}

///|
test "later valid starts survive failed earlier spans and preserve successful suffix paths" {
  let db = @moonseqmine.database([[[1], [1], [2], [2], [3]], [[1], [2], [3]]])
  let p = @moonseqmine.pattern([[1], [2], [3]])
  let c = @moonseqmine.constraints(max_gap=1, max_span=3)
  let ws = @moonseqmine.witnesses(db, p, constraints=c)
  assert_eq(ws.map(fn(w) { (w.sequence_id, w.positions) }), [
    (0, [1, 2, 4]),
    (0, [1, 3, 4]),
    (1, [0, 1, 2]),
  ])
  assert_eq(@moonseqmine.supporting_ids(db, p, constraints=c), [0, 1])
  assert_eq(@moonseqmine.support_index(db).query_ids(p, constraints=c), [0, 1])
}

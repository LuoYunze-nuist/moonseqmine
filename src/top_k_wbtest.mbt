///|
test "top_k returns stable exact ranking with support ties" {
  let db = database([[[1], [2], [3]], [[1], [2]], [[1], [3]], [[2], [3]]])
  let found = top_k(db, 4, max_items=2)
  assert_eq(found.length(), 4)
  assert_eq(
    found.map(fn(record) { (pattern_key(record.pattern), record.support) }),
    [("1", 3), ("2", 3), ("3", 3), ("1;2", 2)],
  )
}

///|
test "top_k returns every available pattern when k is larger" {
  let db = database([[[1], [2]], [[1]], []])
  let found = top_k(db, 99, max_items=2)
  assert_eq(found, [
    { pattern: pattern([[1]]), support: 2, },
    { pattern: pattern([[2]]), support: 1, },
    { pattern: pattern([[1], [2]]), support: 1, },
  ])
}

///|
test "top_k rejects nonpositive k and invalid budgets" {
  let db = database([[[1]]])
  for k in [0, -1] {
    let failed = try {
      ignore(top_k(db, k))
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(failed)
  }
  let failed = try {
    ignore(top_k(db, 1, max_items=0))
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(failed)
  for invalid in [(65, 1000000, 10000000), (8, 0, 10000000), (8, 1000000, 0)] {
    let failed = try {
      ignore(
        top_k(
          db,
          1,
          max_items=invalid.0,
          max_states=invalid.1,
          max_steps=invalid.2,
        ),
      )
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(failed)
  }
}

///|
test "top_k needs only the singleton projection for wide short-key ties" {
  let items = Array::makei(24, fn(i) { i })
  let db = database([[items]])
  assert_eq(top_k(db, 1), [{ pattern: pattern([[0]]), support: 1, }])
  // One initial state, then one state per item. Neither I nor S should grow.
  for events in [[items], items.map(fn(i) { [i] })] {
    let tied = database([events])
    for k in [1, 5, 24] {
      let ranked = top_k(tied, k, max_states=25, max_steps=24 + events.length())
      assert_eq(ranked.length(), k)
      for i, record in ranked {
        assert_eq(record, { pattern: pattern([[i]]), support: 1, })
      }
    }
  }
}

///|
test "top_k keeps tied I and S extensions that beat longer or equal-length keys" {
  let db = database([[[1, 2, 10, 200, 9999], [0]]])
  let keys = ["0", "1", "2", "10", "1,2", "1;0", "200", "2;0", "1,10"]
  for k in [5, 6, 7, 8, 9] {
    let ranked = top_k(db, k)
    assert_eq(ranked.length(), k)
    for i, record in ranked {
      assert_eq((pattern_key(record.pattern), record.support), (keys[i], 1))
    }
  }
}

///|
test "top_k rechecks the cutoff after I before spending the S budget" {
  let db = database([[[1, 2, 900], [3]]])
  // After the root projection (5 states, 6 steps), I adds 2 states in 3
  // steps. The new fourth key "1,2" beats every S extension of "1".
  let ranked = top_k(db, 4, max_states=7, max_steps=9)
  assert_eq(ranked.map(fn(r) { pattern_key(r.pattern) }), ["1", "2", "3", "1,2"])
  // With another slot, "1;3" can still displace "900". Budget failure is real.
  let exhausted = try {
    ignore(top_k(db, 5, max_states=7))
    false
  } catch {
    Resource(_) => true
    _ => false
  }
  assert_true(exhausted)
}

///|
fn check_top_k_oracle(db : Database, max_items : Int32) -> Unit raise {
  let expected : Array[(String, Int32)] = []
  for key, support in brute_counts(db, max_items, constraints()) {
    expected.push((key, support))
  }
  expected.sort_by(fn(a, b) {
    let support_order = b.1.compare(a.1)
    if support_order != 0 {
      support_order
    } else if a.0.length() != b.0.length() {
      a.0.length().compare(b.0.length())
    } else {
      a.0.compare(b.0)
    }
  })
  for k = 1; k <= expected.length() + 1; k = k + 1 {
    let actual = top_k(db, k, max_items~)
    assert_eq(actual.length(), k.min(expected.length()))
    for i = 0; i < actual.length(); i = i + 1 {
      assert_eq(
        (pattern_key(actual[i].pattern), actual[i].support),
        expected[i],
      )
    }
  }
}

///|
test "top_k agrees with an independent powerset oracle" {
  let db = database([[[1, 2], [3]], [[1], [2, 3]], [[1, 3], [2]], [[2], [3]]])
  check_top_k_oracle(db, 3)
}

///|
test "top_k matches every oracle cutoff with mixed key widths and repeated events" {
  let db = database([
    [[0, 2, 1000], [2, 10], [0]],
    [[2, 1000], [0, 10], [0]],
    [[1000], [2, 10], [1000]],
    [[10, 1000], [10]],
    [],
  ])
  for max_items in [1, 2, 3, 4] {
    check_top_k_oracle(db, max_items)
  }
}

///|
test "top_k handles empty inputs and the declared item budget" {
  assert_eq(top_k(database([]), 3), [])
  assert_eq(top_k(database([[], []]), 3), [])
  let db = database([[[1], [2]], [[1, 2]], [[2], [1]]])
  assert_eq(top_k(db, 20, max_items=1), [
    { pattern: pattern([[1]]), support: 3, },
    { pattern: pattern([[2]]), support: 3, },
  ])
}

///|
test "top_k counts a sequence once despite repeated embeddings" {
  let db = database([[[1], [1], [1], [2]], [[1], [2]]])
  let found = top_k(db, 4, max_items=2)
  assert_eq(
    found.map(fn(record) { (pattern_key(record.pattern), record.support) }),
    [("1", 2), ("2", 2), ("1;2", 2), ("1;1", 1)],
  )
}

///|
test "top_k uses string pattern keys for deterministic multi-digit ties" {
  let db = database([[[2]], [[10]], [[2, 10]], [[10, 2]]])
  let found = top_k(db, 4, max_items=1)
  assert_eq(
    found.map(fn(record) { (pattern_key(record.pattern), record.support) }),
    [("2", 3), ("10", 3)],
  )
}

///|
test "top_k reports valid resource exhaustion without partial output" {
  let db = database([[[1]]])
  for limits in [(1, 10000000), (1000000, 1)] {
    let failed = try {
      ignore(top_k(db, 1, max_states=limits.0, max_steps=limits.1))
      false
    } catch {
      Resource(_) => true
      _ => false
    }
    assert_true(failed)
  }
}

///|
test "top_k validates manually constructed databases" {
  let malformed : Database = { sequences: [[[2, 1]]], }
  let failed = try {
    ignore(top_k(malformed, 1))
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(failed)
}

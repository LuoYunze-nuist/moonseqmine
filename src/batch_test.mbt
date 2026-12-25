///|
test "a shared dictionary keeps opposite paths distinct and resolves ties consistently" {
  let (fg, dict) = @moonseqmine.encode_labeled_sequences([[["login"], ["pay"]]])
  let bg = @moonseqmine.encode_labeled_sequences_with_dictionary(
    [[["pay"], ["login"]]],
    dict,
  )
  let p = @moonseqmine.pattern([[0], [1]])
  let group = @moonseqmine.compare_cohorts(fg, bg, [p])[0]
  assert_eq((group.foreground_support, group.background_support), (1, 0))
  assert_eq(group.difference, 1.0)
  for db in [fg, bg] {
    let winner = @moonseqmine.top_k(db, 1, max_items=1)[0].pattern
    assert_eq(@moonseqmine.label_of(dict, winner.itemsets[0][0]), Some("login"))
  }
}

///|
test "reject a malformed later event without allocating shared IDs" {
  let dictionary = @moonseqmine.label_dictionary()
  assert_eq(@moonseqmine.intern_label(dictionary, "a"), 0)
  let failed = try {
    ignore(
      @moonseqmine.encode_labeled_sequences_with_dictionary(
        [[["b"]], [["c"], []]],
        dictionary,
      ),
    )
    false
  } catch {
    @moonseqmine.Invalid(_) => true
    _ => false
  }
  assert_true(failed)
  assert_eq(@moonseqmine.label_of(dictionary, 1), None)
  let db = @moonseqmine.encode_labeled_sequences_with_dictionary(
    [[["c", "a", "c"]]],
    dictionary,
  )
  assert_eq(db.sequences, [[[0, 1]]])
  assert_eq(@moonseqmine.label_of(dictionary, 1), Some("c"))
}

///|
test "strict SPMF rejects joined and split records without changing stream parsing" {
  let merged = "1 -1\n2 -1 -2\n1 -1 2 -1 -2\n"
  assert_eq(@moonseqmine.parse_spmf(merged).sequences, [[[1], [2]], [[1], [2]]])
  for
    text in [
      merged, "1\r-1 -2", "1 -1 -2 -2", "-2 -2", "1 -1\r\n# header\n-2", "1 -1",
      "1", "-2 # extra",
    ] {
    let rejected = try {
      ignore(@moonseqmine.parse_spmf_lines(text))
      false
    } catch {
      @moonseqmine.Parse(_) => true
      _ => false
    }
    assert_true(rejected, msg=text)
  }
  let text = " # header\r\n-2\r\n\t% note\r1 -1 -2\t\r\n  \n@ meta\n2 -1 -2"
  let db = @moonseqmine.parse_spmf_lines(text)
  assert_eq(db.sequences, [[], [[1]], [[2]]])
  assert_eq(@moonseqmine.parse_spmf_lines(@moonseqmine.format_spmf(db)), db)
}

///|
test "same support under adjacency does not imply the same supporting records" {
  let db = @moonseqmine.database([[[1], [2], [3]], [[1], [3]]])
  let c = @moonseqmine.constraints(max_gap=0)
  let small = @moonseqmine.pattern([[1], [3]])
  let large = @moonseqmine.pattern([[1], [2], [3]])
  let family : Array[@moonseqmine.FrequentPattern] = [
    { pattern: small, support: 1, },
    { pattern: large, support: 1, },
  ]
  assert_eq(@moonseqmine.closed_patterns(family), [family[1]])
  assert_eq(
    @moonseqmine.closed_patterns_by_ids(db, family, constraints=c),
    family,
  )
  let single = @moonseqmine.database([[[1], [2], [3]]])
  assert_eq(@moonseqmine.closed_patterns_by_ids(single, family), [family[1]])
  let stale = try {
    ignore(@moonseqmine.closed_patterns_by_ids(db, family))
    false
  } catch {
    @moonseqmine.Invalid(_) => true
    _ => false
  }
  assert_true(stale)
  let exhausted = try {
    ignore(
      @moonseqmine.closed_patterns_by_ids(
        db,
        family,
        constraints=c,
        max_steps=1,
      ),
    )
    false
  } catch {
    @moonseqmine.Resource(_) => true
    _ => false
  }
  assert_true(exhausted)
}

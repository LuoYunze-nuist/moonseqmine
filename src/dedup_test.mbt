///|
test "one record contributes once even with duplicate labels and multiple embeddings" {
  let db = @moonseqmine.database([[[1, 1], [1], [1], [2]], [[1], [2]], []])
  let p = @moonseqmine.pattern([[1], [1], [2]])
  let found = @moonseqmine.mine(db, @moonseqmine.options(1, max_items=3))
  assert_eq(found.filter(fn(r) { r.pattern == p }).map(fn(r) { r.support }), [1])
  assert_eq(@moonseqmine.witnesses(db, p).length(), 3)
  assert_eq(@moonseqmine.supporting_ids(db, p), [0])
  let index = @moonseqmine.support_index(db)
  assert_eq(index.query_ids(p), [0])
  let summary = @moonseqmine.summarize_database(db)
  assert_eq(summary.alphabet[0].sequence_support, 2)
  assert_eq(summary.alphabet[0].event_occurrences, 4)
  let rejected = try {
    ignore(@moonseqmine.select_sequences(db, [1, 1]))
    false
  } catch {
    @moonseqmine.Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
}

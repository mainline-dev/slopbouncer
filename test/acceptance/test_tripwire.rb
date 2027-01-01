# frozen_string_literal: true

require_relative '../dsl/dsl'

# Slopbouncer is a tripwire. A finding is a stop when a test checks less, or
# was not checked at all: an assertion removed, a test deleted, skipped or
# left asserting nothing, a file it could not read. It is a note when a test
# checks something different: a value it expects, the thing it checks, or a
# helper it asserts through was edited. Only a stop stops anything.
describe 'a commit whose tests only check something different' do
  include SlopbouncerDSL

  def basket(*lines, priced: 'assert_equal 9, price')
    "describe 'Basket' do\n  it 'adds up' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\n  it 'is priced' do\n    #{priced}\n  end\nend\n"
  end

  def python_basket(*lines)
    { 'tests/test_basket.py' => "def test_adds_up(basket):\n#{lines.map { |line| "    #{line}\n" }.join}\n\ndef test_is_priced(basket):\n    assert basket.price == 9\n" }
  end

  before do
    given(the_test_file => basket('assert_equal 5, total', 'assert_equal 2, size'))
    install_the_commit_hook
  end

  it 'goes through, and is told what changed and that it stops nothing' do
    stage basket('assert_equal 6, total', 'assert_equal 2, size')

    committed = commit_staged('Six now')

    assert_equal 0, committed.status
    assert committed_as?('Six now')
    assert_includes committed.error, "#{the_test_file}: Basket adds up: expected_value_changed: 5 → 6"
    assert_includes committed.error, 'does not stop the commit'
    refute_includes committed.error, 'Test changes:'
  end

  it 'goes through for a Python test as well' do
    given python_basket('assert basket.total == 5')
    stage python_basket('assert basket.total == 6')

    committed = commit_staged('Six now')

    assert_equal 0, committed.status
    assert_includes committed.error, 'tests/test_basket.py: test_adds_up: expected_value_changed: 5 → 6'
  end

  it 'is stopped for the test that checks less, and asked for a reason for that one only' do
    stage basket('assert_equal 6, total', 'assert_equal 2, size', priced: 'price')

    stopped = commit_staged('Six now')

    assert_equal 1, stopped.status
    assert_includes stopped.error, "Test changes:\n- #{the_test_file}: Basket is priced: \n"
    refute_includes stopped.error, "- #{the_test_file}: Basket adds up:"
    assert_includes stopped.error, "#{the_test_file}: Basket adds up: expected_value_changed: 5 → 6"
    assert_operator stopped.error.index('no reason'), :<, stopped.error.index('expected_value_changed')
  end

  it 'goes through once the stop is explained, with nothing said for the note' do
    stage basket('assert_equal 6, total', 'assert_equal 2, size', priced: 'price')

    committed = commit_staged("Six now\n\nTest changes:\n- #{the_test_file}: Basket is priced: priced elsewhere\n")

    assert_equal 0, committed.status
  end

  it 'is counted apart from the commits that were stopped' do
    stage basket('assert_equal 6, total', 'assert_equal 2, size')
    commit_staged('Six now')
    stage basket('assert_equal 6, total')
    commit_staged('Simpler')

    assert_equal [2, 1, 1, 1], stats.values_at('checked', 'stopped', 'findings', 'notes')
  end
end

describe 'the report of a change' do
  include SlopbouncerDSL

  def tests(total: 5, size: 'assert_equal 2, size')
    { 'test/test_basket.rb' => "describe 'Basket' do\n  it 'adds up' do\n    assert_equal #{total}, total\n  end\nend\n",
      'test/test_size.rb' => "describe 'Basket' do\n  it 'counts' do\n    assert true\n    #{size}\n  end\nend\n" }
  end

  it 'passes the strict command when tests only check something different' do
    given tests
    change tests(total: 6)

    assert_equal 0, checked_strictly.status
  end

  it 'fails the strict command for a test that checks less' do
    given tests
    change tests(total: 6, size: '')

    assert_equal 1, checked_strictly.status
  end

  it 'lists what stops first, and marks each note as one' do
    given tests
    change tests(total: 6, size: '')

    assert_equal "test/test_size.rb: Basket counts: assertion_removed: assert_equal 2, size\n" \
                 "note: test/test_basket.rb: Basket adds up: expected_value_changed: 5 → 6\n", plain_report
  end

  it 'says of each finding whether it is a stop or a note to a program that asks' do
    given tests
    change tests(total: 6, size: '')

    assert_equal [%w[expected_value_changed note], %w[assertion_removed stop]], findings.map { |finding| finding.values_at('rule', 'kind') }
  end

  it 'lays out what stops and what is only different apart at a terminal' do
    given tests
    change tests(total: 6, size: '')

    assert_equal <<~SHOWN.strip, shown_in_a_terminal(environment: { 'NO_COLOR' => '1' }).strip
      test/test_size.rb
        Basket counts
          assertion_removed  assert_equal 2, size

      1 test looks weaker in 1 file

      These check something different, which stops nothing:

      test/test_basket.rb
        Basket adds up
          expected_value_changed  5 → 6

      1 test checks something different in 1 file
    SHOWN
  end

  it 'says no test looks weaker when tests only check something different' do
    given tests
    change tests(total: 6)

    assert_includes shown_in_a_terminal(environment: { 'NO_COLOR' => '1' }), "No tests look weaker.\n\nThese check something different"
  end
end

describe 'an agent about to finish with tests that only check something different' do
  include SlopbouncerDSL

  def basket(*lines)
    "describe 'Basket' do\n  it 'adds up' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  it 'is let finish, and told nothing' do
    given basket('assert_equal 5, total')
    edit_without_committing basket('assert_equal 6, total')

    told = as_the_agents_stop_hook

    assert_equal [0, ''], [told.status, told.error]
  end

  it 'is sent back for what checks less, and told what is only different without being asked about it' do
    given(the_test_file => basket('assert_equal 5, total'), 'test/test_size.rb' => basket('assert_equal 2, size', 'assert true'))
    edit_without_committing(the_test_file => basket('assert_equal 6, total'), 'test/test_size.rb' => basket('assert true'))

    told = as_the_agents_stop_hook

    assert_equal 2, told.status
    assert_includes told.error, 'looks to weaken 1 existing test.'
    assert_includes told.error, 'test/test_size.rb: Basket adds up: assertion_removed: assert_equal 2, size'
    assert_operator told.error.index('For each one'), :<, told.error.index('expected_value_changed: 5 → 6')
  end
end

# A project can say which rules stop a commit. Saying so changes what
# Slopbouncer will stop, so a change to it is a stop of its own.
describe 'a project that says what stops a commit' do
  include SlopbouncerDSL

  def basket(*lines)
    "describe 'Basket' do\n  it 'adds up' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  it 'is stopped for a rule it has put among the stops' do
    given(the_test_file => basket('assert_equal 5, total'), '.slopbouncer.yml' => "stops:\n  - expected_value_changed\n")
    install_the_commit_hook
    stage basket('assert_equal 6, total')

    stopped = commit_staged('Six now')

    assert_equal 1, stopped.status
    assert_includes stopped.error, "Test changes:\n- #{the_test_file}: Basket adds up: \n"
  end

  it 'is not stopped for a rule it has put among the notes' do
    given(the_test_file => basket('assert_equal 5, total', 'total'), '.slopbouncer.yml' => "notes:\n  - no_assertions\n  - assertion_removed\n")
    install_the_commit_hook
    stage basket('total')

    committed = commit_staged('Simpler')

    assert_equal 0, committed.status
    assert_includes committed.error, 'no_assertions'
  end

  it 'is stopped for a change to what stops, saying what it now stops for and no longer does' do
    given(the_test_file => basket('assert_equal 5, total'), '.slopbouncer.yml' => "stops:\n  - helper_changed\n")
    change('.slopbouncer.yml' => "stops:\n  - expected_value_changed\nnotes:\n  - skip_added\n")

    assert_equal [['what stops a commit', 'stops_changed', 'stop']], findings.map { |finding| finding.values_at('test', 'rule', 'kind') }
    assert_equal 'now stops for expected_value_changed; no longer stops for helper_changed, skip_added', findings.first['detail']
  end

  it 'cannot make a change to its own settings only a note' do
    given(the_test_file => basket('assert_equal 5, total'))
    change('.slopbouncer.yml' => "notes:\n  - skip_added\n  - stops_changed\n  - equivalents_changed\nequivalents:\n  - [assert_equal, assert_same]\n")

    assert_equal [%w[equivalents_changed stop], %w[stops_changed stop]], findings.map { |finding| finding.values_at('rule', 'kind') }
  end
end

# An assertion turned into another kind used to read as an assertion
# removed. It is a stop only when the check is gone or visibly weaker. When
# the test still has an assertion about the same thing, given at least as
# much to hold it to, the assertion was changed, which is a note.
describe 'an assertion turned into another kind' do
  include SlopbouncerDSL

  def ruby(line)
    { 'test/test_basket.rb' => "describe 'Basket' do\n  it 'adds up' do\n    #{line}\n  end\nend\n" }
  end

  def python(line)
    { 'tests/test_basket.py' => "def test_adds_up(basket, e):\n    #{line}\n" }
  end

  def what_changed
    findings.map { |finding| finding.values_at('rule', 'kind', 'before', 'after') }
  end

  it 'is a note in Ruby when the new one is about the same thing and is given as much' do
    given ruby('refute_empty basket.items')
    change ruby('assert_equal [2, 3], basket.items')

    assert_equal [['assertion_changed', 'note', 'refute_empty basket.items', 'assert_equal [2, 3], basket.items']], what_changed
  end

  it 'is a stop in Ruby when the new one is given less to hold the thing to' do
    given ruby('assert_equal 5, basket.total')
    change ruby('assert basket.total')

    assert_equal [['assertion_removed', 'stop', nil, nil]], what_changed
  end

  it 'is a stop in Ruby when the new one is about something else' do
    given ruby('assert_equal 5, basket.total')
    change ruby('assert_includes basket.items, 5')

    assert_equal [['assertion_removed', 'stop', nil, nil]], what_changed
  end

  it 'is a note for an RSpec matcher swapped for one that is given as much' do
    given('spec/basket_spec.rb' => "RSpec.describe Basket do\n  it 'adds up' do\n    expect(basket.total).to eq(5)\n  end\nend\n")
    change('spec/basket_spec.rb' => "RSpec.describe Basket do\n  it 'adds up' do\n    expect(basket.total).to be_within(0.1).of(5)\n  end\nend\n")

    assert_equal [%w[assertion_changed note]], findings.map { |finding| finding.values_at('rule', 'kind') }
  end

  it 'is a note in Python when the new one holds the same thing to more' do
    given python('assert e.value.args[0] == "x"')
    change python('assert e.value.msg == e.value.args[0] == "x"')

    assert_equal [['assertion_changed', 'note', 'assert e.value.args[0] == "x"', 'assert e.value.msg == e.value.args[0] == "x"']], what_changed
  end

  it 'is a stop in Python when the new one is given less to hold the thing to' do
    given python('assert basket.total == 5')
    change python('assert basket.total')

    assert_equal [['assertion_removed', 'stop', nil, nil]], what_changed
  end

  it 'is a stop in Python when the new one is about something else' do
    given python('assert basket.total == 5')
    change python('assert basket.size == 2')

    assert_equal [['assertion_removed', 'stop', nil, nil]], what_changed
  end

  it 'is a stop when two assertions about one thing become one' do
    given ruby("assert_equal 5, basket.total\n    assert_kind_of Integer, basket.total")
    change ruby('assert_operator basket.total, :>, 4')

    assert_equal %w[assertion_changed assertion_removed], findings.map { |finding| finding['rule'] }.sort
  end
end

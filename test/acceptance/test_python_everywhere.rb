# frozen_string_literal: true

require_relative '../dsl/dsl'

# Everything Slopbouncer does with a Ruby test file it does with a Python
# one: the commit hook, the reasons in commit messages, the turn-end hook,
# the report and the settings file.
describe 'a change to Python tests' do
  include SlopbouncerDSL

  def basket(*assertions)
    { 'tests/test_basket.py' => "class TestBasket:\n    def test_adds_up(self, basket):\n#{assertions.map { |line| "        #{line}\n" }.join}" }
  end

  def as_it_was
    basket('assert basket.total == 5', 'assert basket.size == 2')
  end

  def weaker
    basket('assert basket.total == 5')
  end

  def explained
    "Make the basket simpler\n\nTest changes:\n- tests/test_basket.py: TestBasket test_adds_up: size moved to its own test\n"
  end

  it 'is stopped at commit time until the message says why' do
    given as_it_was
    install_the_commit_hook
    stage weaker

    stopped = commit_staged('Make the basket simpler')
    committed = commit_staged(explained)

    assert_equal 1, stopped.status
    assert_includes stopped.error, 'tests/test_basket.py: TestBasket test_adds_up: assertion_removed: assert basket.size == 2'
    assert_includes stopped.error, "Test changes:\n- tests/test_basket.py: TestBasket test_adds_up: "
    assert_equal [0, ''], [committed.status, committed.error]
  end

  it 'goes through at commit time when it only adds a test' do
    given as_it_was
    install_the_commit_hook
    stage('tests/test_basket.py' => "#{as_it_was.values.first}\n    def test_is_new(self):\n        assert True\n")

    committed = commit_staged('Add a test')

    assert_equal [0, ''], [committed.status, committed.error]
  end

  it 'goes through at commit time, read as staged, whatever else is in the working tree' do
    given as_it_was
    install_the_commit_hook
    stage('shop.py' => "class Basket:\n    pass\n")
    edit_without_committing weaker

    assert_equal 0, commit_staged('Add the basket').status
  end

  it 'has the reason a commit message gives it listed by the range command' do
    given as_it_was
    change_saying explained, weaker

    assert_equal [['TestBasket test_adds_up', 'assertion_removed', 'size moved to its own test']], flagged_with_reasons
    assert_equal 0, checked_strictly.status
  end

  it 'fails the strict command when nothing explains it' do
    given as_it_was
    change weaker

    assert_equal 1, checked_strictly.status
    assert_equal "tests/test_basket.py: TestBasket test_adds_up: assertion_removed: assert basket.size == 2\n", plain_report
  end

  it 'is laid out by file at a terminal' do
    given as_it_was
    change weaker

    assert_equal "tests/test_basket.py\n  TestBasket test_adds_up\n    assertion_removed  assert basket.size == 2\n\n1 test looks weaker in 1 file",
      shown_in_a_terminal(environment: { 'NO_COLOR' => '1' }).strip
  end

  it 'sends an agent back before anything is committed' do
    given as_it_was
    edit_without_committing weaker

    told = as_the_agents_stop_hook

    assert_equal 2, told.status
    assert_includes told.error, 'tests/test_basket.py: TestBasket test_adds_up: assertion_removed: assert basket.size == 2'
  end

  it 'is read with the settings in the working tree when the work is not committed' do
    given basket('sees_total(basket, 5)', 'assert basket.size == 2')
    edit_without_committing basket('assert basket.size == 2').merge('.slopbouncer.yml' => "assertions:\n  - sees_total\n")

    assert_equal [['TestBasket test_adds_up', 'assertion_removed']], flagged_since_base
  end

  it 'is counted in the commit hook\'s log' do
    given as_it_was
    install_the_commit_hook
    stage weaker
    commit_staged('Make the basket simpler')

    assert_equal [1, 1, 1], stats.values_at('checked', 'stopped', 'findings')
  end
end

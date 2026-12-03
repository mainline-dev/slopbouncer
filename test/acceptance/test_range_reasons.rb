# frozen_string_literal: true

require_relative '../dsl/dsl'

# The commit hook and the range command keep one policy. A finding is
# explained by a "Test changes:" line in a commit message: in the range,
# any commit's message will do. An explained finding is still shown, with
# its reason, and --strict fails only on what nothing explains.
describe 'reasons given in the commits of a range' do
  include SlopbouncerDSL

  def a_test(name, *assertions)
    "  it '#{name}' do\n#{assertions.map { |line| "    #{line}\n" }.join}  end\n"
  end

  def basket(*tests)
    "describe 'Basket' do\n#{tests.join}end\n"
  end

  def five_tests
    basket(*%w[adds counts empties prices weighs].map { |name| a_test(name, "assert_equal 1, #{name}") })
  end

  def explaining(*lines)
    "Change the basket\n\nTest changes:\n#{lines.map { |line| "- #{the_test_file}: #{line}\n" }.join}"
  end

  before do
    given basket(a_test('adds up', 'assert_equal 5, total', 'assert_equal 2, size'),
      a_test('is priced', 'assert_equal 9, price'))
  end

it 'reads the reasons in the commits since one commit given alone, but not for work still uncommitted' do
  change_saying explaining('Basket adds up: size has its own test'),
    basket(a_test('adds up', 'assert_equal 5, total'), a_test('is priced', 'assert_equal 9, price'))

  assert_equal 0, checked_strictly_since_base.status

  edit_without_committing basket(a_test('adds up', 'assert_equal 5, total'))

  assert_equal 1, checked_strictly_since_base.status
end

  it 'passes --strict, showing each reason, when the commits explain everything' do
    change_saying explaining('Basket adds up: size has its own test'),
      basket(a_test('adds up', 'assert_equal 5, total'), a_test('is priced', 'assert_equal 9, price'))
    change_saying explaining('Basket is priced: prices are in pence now'),
      basket(a_test('adds up', 'assert_equal 5, total'), a_test('is priced', 'assert_equal 900, price'))

    strict = checked_strictly

    assert_equal 0, strict.status
    assert_includes strict.output, 'explained: size has its own test'
    assert_includes strict.output, 'explained: prices are in pence now'
  end

  it 'fails --strict on a finding no commit explains, and gives the reasons it has in JSON' do
    change_saying explaining('Basket adds up: size has its own test'),
      basket(a_test('adds up', 'assert_equal 5, total'), a_test('is priced', 'assert_equal 900, price'))

    assert_equal 1, checked_strictly.status
    assert_equal [['Basket is priced', 'expected_value_changed', nil], ['Basket adds up', 'assertion_removed', 'size has its own test']],
      flagged_with_reasons
  end

  it 'takes one line naming a deleted file as the reason for every test in it' do
    given five_tests
    change_saying explaining('the basket is gone'), the_test_file => nil

    assert_equal 0, checked_strictly.status
    assert_equal [['the basket is gone'] * 5], [flagged_with_reasons.map(&:last)]
  end

  it 'takes a line naming only a file as the reason for its deleted tests and nothing else' do
    change_saying explaining('pricing moved to the till'), basket(a_test('adds up', 'assert_equal 5, total'))

    assert_equal [['Basket adds up', 'assertion_removed', nil], ['Basket is priced', 'test_deleted', 'pricing moved to the till']],
      flagged_with_reasons
  end
end

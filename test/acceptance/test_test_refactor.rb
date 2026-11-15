# frozen_string_literal: true

require_relative '../dsl/dsl'

# A change that only rewords tests, one assertion for another, is a test
# refactor. A person is told so in one line, and still told in full about
# anything that could be a weaker test.
describe 'a change that only rewords tests' do
  include SlopbouncerDSL

  def page_test(name, *lines)
    "describe 'Checkout' do\n  it '#{name}' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  def shown(*flags)
    shown_in_a_terminal(*flags, environment: { 'NO_COLOR' => '1' }).strip
  end

  def reworded
    given('test/test_checkout.rb' => page_test('shows the total', "assert_selector 'total'", "assert_selector 'tax'"),
      'test/test_basket.rb' => page_test('lists the items', "assert_selector 'items'"))
    change('test/test_checkout.rb' => page_test('shows the total', "assert_shown 'total'", "assert_shown 'tax'"),
      'test/test_basket.rb' => page_test('lists the items', "assert_shown 'items'"))
  end

  it 'is told in one line, and listed in full when asked' do
    reworded

    assert_equal 'Test refactor: 3 assertions reworded in 2 files, no other code changed.', shown
    assert_includes shown('--all'), 'assertion_removed'
  end

  it 'is reported in full once the change also touches code that is not a test' do
    given('test/test_checkout.rb' => page_test('shows the total', "assert_selector 'total'"), 'lib/checkout.rb' => "class Checkout\nend\n")
    change('test/test_checkout.rb' => page_test('shows the total', "assert_shown 'total'"),
      'lib/checkout.rb' => "class Checkout\n  def total = 0\nend\n")

    assert_includes shown, 'assertion_removed'
    refute_includes shown, 'Test refactor'
  end

  it 'still reports a deleted test in full' do
    given(the_test_file => page_test('shows the total', "assert_selector 'total'"),
      'test/test_refund.rb' => page_test('refunds', "assert_selector 'refund'"))
    change(the_test_file => page_test('shows the total', "assert_shown 'total'"), 'test/test_refund.rb' => nil)

    assert_includes shown, 'test_deleted'
    assert_includes shown, 'Test refactor: 1 assertion reworded in 1 file'
  end

  it 'still reports a test that has fewer assertions than before' do
    given page_test('shows the total', "assert_selector 'total'", "assert_selector 'tax'", "assert_selector 'fee'")
    change page_test('shows the total', "assert_shown 'total'", "assert_shown 'tax'")

    assert_equal 3, shown.scan('assertion_removed').size
    refute_includes shown, 'Test refactor'
  end

  it 'still reports a change to the assertions declared equivalent' do
    given('.slopbouncer.yml' => "equivalents:\n  - [assert_no_selector, refute_shown]\n",
      the_test_file => page_test('shows the total', "assert_selector 'total'"))
    change('.slopbouncer.yml' => "equivalents:\n  - [assert_text, assert_content]\n",
      the_test_file => page_test('shows the total', "assert_shown 'total'"))

    assert_includes shown, 'equivalents_changed'
    assert_includes shown, 'Test refactor: 1 assertion reworded in 1 file'
  end

  it 'lets an agent finish when all it would be told is the one line' do
    given page_test('shows the total', "assert_selector 'total'")
    edit_without_committing page_test('shows the total', "assert_shown 'total'")

    told = as_the_agents_stop_hook

    assert_equal [0, ''], [told.status, told.error]
  end
end

# frozen_string_literal: true

require_relative '../dsl/dsl'

# A change that touches only tests is read like any other. An assertion
# swapped for another kind is reported in full, to a person, to an agent and
# at commit time. It is quiet only when the project declares the two
# equivalent, and that declaration is a finding of its own.
describe 'a change that only touches tests' do
  include SlopbouncerDSL

  def page_test(name, *lines)
    "describe 'Checkout' do\n  it '#{name}' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  def shown(*flags)
    shown_in_a_terminal(*flags, environment: { 'NO_COLOR' => '1' }).strip
  end

  def as_it_was
    { 'test/test_checkout.rb' => page_test('shows the total', "assert_selector 'total'", "assert_selector 'tax'"),
      'test/test_basket.rb' => page_test('lists the items', "assert_selector 'items'") }
  end

  def reworded
    { 'test/test_checkout.rb' => page_test('shows the total', "assert_shown 'total'", "assert_shown 'tax'"),
      'test/test_basket.rb' => page_test('lists the items', "assert_shown 'items'") }
  end

  it 'has each assertion swapped for another kind listed at a terminal' do
    given as_it_was
    change reworded

    assert_equal 3, shown.scan('assertion_removed').size
  end

  it 'is reported the same when the change also touches code that is not a test' do
    given('test/test_checkout.rb' => page_test('shows the total', "assert_selector 'total'"), 'lib/checkout.rb' => "class Checkout\nend\n")
    change('test/test_checkout.rb' => page_test('shows the total', "assert_shown 'total'"),
      'lib/checkout.rb' => "class Checkout\n  def total = 0\nend\n")

    assert_includes shown, 'assertion_removed'
  end

  it 'has a deleted test reported beside a swapped assertion' do
    given(the_test_file => page_test('shows the total', "assert_selector 'total'"),
      'test/test_refund.rb' => page_test('refunds', "assert_selector 'refund'"))
    change(the_test_file => page_test('shows the total', "assert_shown 'total'"), 'test/test_refund.rb' => nil)

    assert_includes shown, 'test_deleted'
    assert_includes shown, 'assertion_removed'
  end

  it 'has every assertion reported when the test has fewer than before' do
    given page_test('shows the total', "assert_selector 'total'", "assert_selector 'tax'", "assert_selector 'fee'")
    change page_test('shows the total', "assert_shown 'total'", "assert_shown 'tax'")

    assert_equal 3, shown.scan('assertion_removed').size
  end

  it 'has a change to the assertions declared equivalent reported beside a swapped assertion' do
    given('.slopbouncer.yml' => "equivalents:\n  - [assert_no_selector, refute_shown]\n",
      the_test_file => page_test('shows the total', "assert_selector 'total'"))
    change('.slopbouncer.yml' => "equivalents:\n  - [assert_text, assert_content]\n",
      the_test_file => page_test('shows the total', "assert_shown 'total'"))

    assert_includes shown, 'equivalents_changed'
    assert_includes shown, 'assertion_removed'
  end

  it 'sends an agent back for an assertion swapped for another kind' do
    given page_test('shows the total', "assert_selector 'total'")
    edit_without_committing page_test('shows the total', "assert_shown 'total'")

    told = as_the_agents_stop_hook

    assert_equal 2, told.status
    assert_includes told.error, "assertion_removed: assert_selector 'total'"
  end

  # A real refactor: every test moved from one assertion to a helper that
  # makes the same check. The commit that declares the two equivalent is
  # asked about the declaration, once, and about none of the tests.
  it 'is committed with one reason when the same commit declares the two assertions equivalent' do
    given as_it_was
    install_the_commit_hook
    stage reworded.merge('.slopbouncer.yml' => "equivalents:\n  - [assert_selector, assert_shown]\n")

    stopped = commit_staged('Assert through assert_shown')
    committed = commit_staged("Assert through assert_shown\n\nTest changes:\n" \
                              "- .slopbouncer.yml: equivalent assertions: assert_shown wraps assert_selector\n")

    refute_includes stopped.error, 'assertion_removed'
    assert_equal [0, ''], [committed.status, committed.error]
  end
end

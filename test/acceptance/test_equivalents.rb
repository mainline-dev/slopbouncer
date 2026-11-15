# frozen_string_literal: true

require_relative '../dsl/dsl'

# A project can say which of its assertions make the same check, so that a
# test moved from one to the other is not reported as weaker.
describe 'assertions a project declares equivalent' do
  include SlopbouncerDSL

  def equivalents
    "equivalents:\n  - [assert_selector, assert_shown]\n"
  end

  def page_test(*lines)
    "describe 'Checkout' do\n  it 'shows the total' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  it 'are not flagged when one is swapped for the other with the same arguments' do
    configure equivalents
    given page_test("assert_selector 'total'")
    change page_test("assert_shown 'total'")

    assert_empty flagged
  end

  it 'are flagged as an edit when one is swapped for the other with different arguments' do
    configure equivalents
    given page_test("assert_selector 'total'")
    change page_test("assert_shown 'subtotal'")

    assert_equal [['assertion_changed', "'total'", "'subtotal'"]], findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  # Declaring two assertions equivalent quiets Slopbouncer about them, so a
  # change to what is declared is shown in the same change it quiets.
  it 'are flagged as changed when what is declared changes, naming what was added and what was removed' do
    given('.slopbouncer.yml' => "equivalents:\n  - [assert_no_selector, refute_shown]\n",
      the_test_file => page_test("assert_selector 'total'"))
    change('.slopbouncer.yml' => equivalents, the_test_file => page_test("assert_shown 'total'"))

    assert_equal [['equivalent assertions', 'equivalents_changed']], flagged
    assert_equal 'added assert_selector = assert_shown; removed assert_no_selector = refute_shown', findings.first['detail']
  end
end

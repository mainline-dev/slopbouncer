# frozen_string_literal: true

require_relative '../dsl/dsl'

# A project's settings are its .slopbouncer.yml as the change has it: for a
# range, the file in the range's last commit; for work not yet committed,
# the file at the root of the repository, wherever the command is run from.
describe 'where the settings are read from' do
  include SlopbouncerDSL

  def page_test(assertion)
    "describe 'Checkout' do\n  it 'shows the total' do\n    #{assertion}\n  end\nend\n"
  end

  def equivalents
    "equivalents:\n  - [assert_selector, assert_shown]\n"
  end

  it 'reads a range against the settings it committed, not a file left in the working tree' do
    given page_test("assert_selector 'total'")
    change page_test("assert_shown 'total'")
    configure equivalents

    assert_equal [['Checkout shows the total', 'assertion_removed']], flagged
  end

  it 'reads work in progress against the settings at the root, from any directory in the repository' do
    configure equivalents
    given page_test("assert_selector 'total'")
    edit_without_committing page_test("assert_shown 'total'")

    assert_empty flagged_since_base_from('lib')
  end
end

# frozen_string_literal: true

require_relative '../dsl/dsl'

# An agent sent back over the same findings on every stop learns to explain
# them by rote, and then a real one is waved through with the rest. So a
# coding agent's hook remembers what it has shown for the work in hand, and
# sends the agent back only for what is new.
describe 'an agent stopping again' do
  include SlopbouncerDSL

  def basket(adds_up, priced)
    "describe 'Basket' do\n  it 'adds up' do\n#{adds_up.map { |line| "    #{line}\n" }.join}  end\n" \
      "  it 'is priced' do\n    #{priced}\n  end\nend\n"
  end

  def as_it_was
    basket(['assert_equal 5, total', 'assert_equal 2, size'], 'assert_equal 9, price')
  end

  def weaker
    basket(['assert_equal 5, total'], 'assert_equal 9, price')
  end

  it 'is let finish when the findings are the ones it was shown, and nothing is left in the working tree' do
    given as_it_was
    edit_without_committing weaker
    as_the_agents_stop_hook

    told = as_the_agents_stop_hook

    assert_equal [0, ''], [told.status, told.error]
    assert_equal [the_test_file], changed_in_the_working_tree
  end

  it 'is sent back for a new finding only, when there is one' do
    given as_it_was
    edit_without_committing weaker
    as_the_agents_stop_hook
    edit_without_committing basket(['assert_equal 5, total'], 'assert_equal 8, price')

    told = as_the_agents_stop_hook

    assert_equal 2, told.status
    assert_includes told.error, 'Basket is priced'
    refute_includes told.error, 'Basket adds up'
  end

  it 'is shown a finding again when it was put right and then brought back' do
    given as_it_was
    edit_without_committing weaker
    as_the_agents_stop_hook
    edit_without_committing as_it_was
    as_the_agents_stop_hook
    edit_without_committing weaker

    assert_equal 2, as_the_agents_stop_hook.status
  end

  it 'remembers nothing once the work is committed' do
    given as_it_was
    edit_without_committing weaker
    as_the_agents_stop_hook
    commit_the_work

    assert_equal 2, as_the_agents_stop_hook.status
  end

  it 'leaves the command run by a person or a pipeline listing every finding' do
    given as_it_was
    edit_without_committing weaker
    as_the_agents_stop_hook
    as_the_agents_stop_hook

    assert_equal [['Basket adds up', 'assertion_removed']], flagged_since_base
    assert_includes reported_since_base, 'Basket adds up'
  end

  it 'is sent back on every stop while the assertions declared equivalent have changed' do
    given('.slopbouncer.yml' => "equivalents:\n  - [assert_selector, assert_shown]\n", the_test_file => as_it_was)
    edit_without_committing('.slopbouncer.yml' => "equivalents:\n  - [assert_selector, assert_text]\n")
    as_the_agents_stop_hook

    told = as_the_agents_stop_hook

    assert_equal 2, told.status
    assert_includes told.error, 'equivalents_changed'
  end
end

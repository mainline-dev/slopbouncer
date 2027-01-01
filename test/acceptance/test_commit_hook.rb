# frozen_string_literal: true

require_relative '../dsl/dsl'

# At commit time, whoever commits: Slopbouncer reads the tests the commit
# changes, as staged, and stops a commit that weakens one until its message
# says why, in a "Test changes:" section. The reason has to be in the commit
# that lands; one given before is offered again, ready to paste.
describe 'a commit that changes tests' do
  include SlopbouncerDSL

  def basket(adds_up, priced = 'assert_equal 9, price')
    <<~RUBY
      describe 'Basket' do
        it 'adds up' do
          #{adds_up.join("\n    ")}
        end
        it 'is priced' do
          #{priced}
        end
      end
    RUBY
  end

  def basket_spec(expectation)
    <<~RUBY
      RSpec.describe Basket do
        it 'adds up' do
          #{expectation}
        end
      end
    RUBY
  end

  def as_it_was
    basket(['assert_equal 5, total', 'assert_equal 2, size'])
  end

  def weaker
    basket(['assert_equal 5, total'])
  end

  def explained(*tests)
    "Make the basket simpler\n\nTest changes:\n#{tests.map { |test| "- #{the_test_file}: #{test}: #{reason}\n" }.join}"
  end

  def reason
    'size moved to its own test'
  end

  before do
    given as_it_was
    install_the_commit_hook
  end

  it 'goes through, saying nothing, when it changes no test' do
    stage 'lib/basket.rb' => "class Basket\nend\n"

    committed = commit_staged('Add the basket')

    assert_equal [0, ''], [committed.status, committed.error]
    assert committed_as?('Add the basket')
  end

  it 'goes through when it only adds tests' do
    stage basket(['assert_equal 5, total', 'assert_equal 2, size', 'assert_equal 1, count'])

    assert_equal 0, commit_staged('Count the items').status
  end

  it 'is stopped when it weakens a test, with each finding on a line and the lines to explain it' do
    stage weaker

    stopped = commit_staged('Make the basket simpler')

    assert_equal 1, stopped.status
    refute committed_as?('Make the basket simpler')
    assert_includes stopped.error, "#{the_test_file}: Basket adds up: assertion_removed: assert_equal 2, size"
    assert_includes stopped.error, "Test changes:\n- #{the_test_file}: Basket adds up: "
    refute_includes stopped.error, '.slopbouncer.yml'
  end

  it 'is stopped when it swaps an assertion for another kind, though it changes only a test' do
    stage basket(['assert true', 'assert_equal 2, size'])

    stopped = commit_staged('Tidy the basket test')

    assert_equal 1, stopped.status
    assert_includes stopped.error, "#{the_test_file}: Basket adds up: assertion_removed: assert_equal 5, total"
  end

  it 'is told, when stopped for a swap, where to declare two assertions equivalent' do
    stage basket(['assert true', 'assert_equal 2, size'])

    assert_includes commit_staged('Tidy the basket test').error, 'under equivalents in .slopbouncer.yml'
  end

  it 'is stopped when it swaps a matcher for another kind, though it changes only a spec' do
    given 'spec/basket_spec.rb' => basket_spec('expect(total).to eq(5)')
    stage 'spec/basket_spec.rb' => basket_spec('expect(total).to be_truthy')

    stopped = commit_staged('Tidy the basket spec')

    assert_equal 1, stopped.status
    assert_includes stopped.error, 'spec/basket_spec.rb: Basket adds up: assertion_removed: expect(total).to eq(5)'
  end

  it 'goes through once its message says why, for each test it weakens' do
    stage weaker

    assert_equal 0, commit_staged(explained('Basket adds up')).status
  end

  it 'is stopped while one test it weakens has no reason, naming only that one' do
    stage basket(['assert_equal 5, total'], 'price')

    stopped = commit_staged(explained('Basket adds up'))

    assert_equal 1, stopped.status
    assert_includes stopped.error, 'Basket is priced'
    refute_includes stopped.error, 'Basket adds up'
  end

it 'asks for one line for a test however many of its checks the commit weakens' do
  stage basket([])

  stopped = commit_staged('Make the basket simpler')

  assert_equal 1, stopped.error.scan("- #{the_test_file}: Basket adds up: ").size
end

  it 'counts a test named without a reason as not explained' do
    stage weaker

    stopped = commit_staged("Make the basket simpler\n\nTest changes:\n- #{the_test_file}: Basket adds up:\n")

    assert_equal 1, stopped.status
  end

  it 'is stopped until one message explains every test it weakens, however many tries it takes' do
    stage basket(['assert_equal 5, total'], 'price')
    commit_staged(explained('Basket adds up'))

    stopped = commit_staged(explained('Basket is priced'))

    assert_equal 1, stopped.status
    assert_includes stopped.error, "- #{the_test_file}: Basket adds up: \n"
  end

  it 'is stopped when the same change is committed again without a reason, offering the one given before' do
    stage weaker
    commit_staged(explained('Basket adds up'))
    undo_the_last_commit_keeping_it_staged

    again = commit_staged('Make the basket simpler')

    assert_equal 1, again.status
    assert_includes again.error, "Test changes:\n- #{the_test_file}: Basket adds up: #{reason}\n"
  end

  it 'offers one line for a test file deleted whole, and takes it as the reason for every test in it' do
    tests = %w[opens closes counts prints totals].map { |name| "  it '#{name}' do\n    assert_equal 1, #{name}\n  end\n" }
    stage 'test/test_till.rb' => "describe 'Till' do\n#{tests.join}end\n"
    commit_staged('Add the till')
    stage 'test/test_till.rb' => nil

    stopped = commit_staged('Drop the till')
    let_through = commit_staged("Drop the till\n\nTest changes:\n- test/test_till.rb: the till is its own gem now\n")

    assert_includes stopped.error, "Test changes:\n- test/test_till.rb: \n"
    assert_equal 0, let_through.status
  end

  it 'reads the change as staged, whatever is left unstaged' do
    edit_without_committing weaker
    stage 'lib/basket.rb' => "class Basket\nend\n"

    assert_equal 0, commit_staged('Add the basket').status

    stage weaker
    edit_without_committing as_it_was

    assert_equal 1, commit_staged('Make the basket simpler').status
  end

  it 'reads its settings as staged, so assertions declared equivalent only in the working tree quiet nothing' do
    given basket(["assert_selector 'total'", 'assert_equal 2, size'])
    edit_without_committing '.slopbouncer.yml' => "equivalents:\n  - [assert_selector, assert_shown]\n"
    stage basket(["assert_shown 'total'", 'assert_equal 2, size'])

    stopped = commit_staged('Tidy the basket test')

    assert_equal 1, stopped.status
    assert_includes stopped.error, "assertion_removed: assert_selector 'total'"
  end

  it 'always asks about a change to the assertions declared equivalent, however often it was explained' do
    stage '.slopbouncer.yml' => "equivalents:\n  - [assert_equal, assert_same]\n"
    commit_staged("Declare equivalents\n\nTest changes:\n- .slopbouncer.yml: equivalent assertions: they compare the same here\n")
    undo_the_last_commit_keeping_it_staged

    assert_equal 1, commit_staged('Declare equivalents').status
  end

  it 'lets the commit through, saying why, when it cannot check it' do
    stage weaker
    stage '.slopbouncer.yml' => "assertions: [unclosed\n"

    let_through = commit_staged('Make the basket simpler')

    assert_equal 0, let_through.status
    assert_includes let_through.error, 'This commit was not checked'
  end

  it 'lets the commit through, saying why, when the command is not there to run' do
    stage weaker

    let_through = commit_staged('Make the basket simpler', on_the_path: false)

    assert_equal 0, let_through.status
    assert_includes let_through.error, 'This commit was not checked'
  end
end

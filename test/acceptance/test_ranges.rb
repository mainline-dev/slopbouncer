# frozen_string_literal: true

require_relative '../dsl/dsl'

# A range names the commits on one side that the other lacks, as git log
# reads it. Whether written with two dots or three, Slopbouncer compares the
# commit where the two sides last met with the second side, so work done
# meanwhile on the first side is not taken for the branch undoing it.
describe 'a range of commits' do
  include SlopbouncerDSL

  def basket(*assertions)
    "describe 'Basket' do\n  it 'adds up' do\n#{assertions.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  before do
    given basket('assert_equal 5, total', 'assert_equal 2, size')
    branch_off 'work'
  end

  it 'reads three dots as it reads two' do
    change basket('assert_equal 5, total')

    assert_equal [['Basket adds up', 'assertion_removed']], flagged_in('main...work')
    assert_equal flagged_in('main..work'), flagged_in('main...work')
  end

  it 'says nothing about a test added on main since the branch began' do
    change 'lib/basket.rb' => "class Basket\nend\n"
    back_on 'main'
    change 'test/test_till.rb' => "describe 'Till' do\n  it 'opens' do\n    assert till.open?\n  end\nend\n"
    back_on 'work'

    assert_empty flagged_in('main..work')
    assert_empty flagged_in('main...work')
  end

  it 'reads one commit given alone from where the branch left it, saying nothing about tests added there since' do
    change 'lib/basket.rb' => "class Basket\nend\n"
    back_on 'main'
    change 'test/test_till.rb' => "describe 'Till' do\n  it 'opens' do\n    assert till.open?\n  end\nend\n"
    back_on 'work'

    assert_empty flagged_in('main')
  end

  it 'says so when the two sides have no commit in common, and stops' do
    start_unrelated 'elsewhere'

    unrelated = slopbouncer_with('main..elsewhere')

    assert_equal 2, unrelated.status
    assert_includes unrelated.error, 'no commit in common'
  end
end

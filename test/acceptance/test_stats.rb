# frozen_string_literal: true

require_relative '../dsl/dsl'

# Every commit the hook checks is logged, so after a while `slopbouncer stats`
# says how often it stopped one, how often an explanation let one through,
# and how often it offered a reason remembered from an earlier commit.
describe 'how often it stops a commit' do
  include SlopbouncerDSL

  def basket(*lines)
    "describe 'Basket' do\n  it 'adds up' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  before do
    given basket('assert_equal 5, total', 'assert_equal 2, size')
    install_the_commit_hook
  end

  it 'counts the commits it checked, those it stopped, the reasons given and those offered again' do
    stage 'lib/basket.rb' => "class Basket\nend\n"
    commit_staged('Add the basket')
    stage basket('assert_equal 5, total')
    commit_staged('Simpler')
    commit_staged("Simpler\n\nTest changes:\n- #{the_test_file}: Basket adds up: size has its own test now\n")
    undo_the_last_commit_keeping_it_staged
    commit_staged('Simpler')

    assert_equal({ 'checked' => 4, 'stopped' => 2, 'findings' => 3, 'notes' => 0, 'explained_in_message' => 1,
                   'reason_offered_from_memory' => 1, 'not_checked' => 0 }, stats)
  end

  it 'has nothing to count before the hook has checked a commit' do
    assert_equal({ 'checked' => 0, 'stopped' => 0, 'findings' => 0, 'notes' => 0, 'explained_in_message' => 0,
                   'reason_offered_from_memory' => 0, 'not_checked' => 0 }, stats)
  end
end

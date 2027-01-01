# frozen_string_literal: true

require_relative '../dsl/dsl'

# A suite with a language of its own keeps it in one place, and nearly
# every test file calls it. A change there is checked by counting the tests
# that assert through what changed, which once meant reading every test
# file in full, one git call each: twenty seconds on a suite of a few
# hundred files. It should cost about what any other change costs.
describe 'a change to a helper that a whole suite asserts through' do
  include SlopbouncerDSL

  FILES = 120

  def dsl(flagged)
    { 'test/dsl/dsl.rb' => "module SuiteDSL\n  def flagged\n    #{flagged}\n  end\n\n  def given(files)\n    @driver.commit(files)\n  end\nend\n" }
  end

  def part_tests(number, total: 2)
    tests = (1..30).map do |test|
      "  it 'does thing #{test}' do\n    given 'lib/part.rb' => 'class Part; end'\n    part = Part.new(#{number}, #{test})\n\n" \
      "    assert_equal [['Part #{number}', 'changed']], flagged\n    assert_equal #{total}, part.size\n    refute_empty part.tags\n  end\n"
    end
    "describe 'part #{number}' do\n  include SuiteDSL\n\n#{tests.join("\n")}end\n"
  end

  def suite
    (1..FILES).to_h { |number| ["test/acceptance/test_part_#{number}.rb", part_tests(number)] }
  end

  def seconds
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  it 'says how many tests assert through it' do
    given suite.merge(dsl('@driver.flagged'))
    change dsl('@driver.flagged.compact')

    assert_equal [%w[flagged helper_changed]], flagged
    assert_includes findings.first['detail'], "#{FILES * 30} tests assert"
  end

  it 'counts only the tests that name it, in the files that name it' do
    given suite.merge(dsl('@driver.flagged'), 'test/test_other.rb' => "describe 'Other' do\n  it 'is apart' do\n    assert_equal 1, unflagged\n  end\nend\n")
    change dsl('@driver.flagged.compact')

    assert_includes findings.first['detail'], "#{FILES * 30} tests assert"
  end

  # Measured against another change to the same suite, so that a slow
  # machine slows both. Before, this change took over ten times as long.
  it 'is checked in about the time any other change to the suite is' do
    given suite.merge(dsl('@driver.flagged'))
    shared = change dsl('@driver.flagged.compact')
    other = change 'test/acceptance/test_part_1.rb' => part_tests(1, total: 3)

    ordinary = Array.new(2) { seconds { flagged_in("#{shared}..#{other}") } }.min
    helper = Array.new(2) { seconds { flagged_in("#{@base}..#{shared}") } }.min

    assert_operator helper, :<, ordinary * 3, "a change to the shared helper took #{helper.round(2)}s, and another change #{ordinary.round(2)}s"
  end
end

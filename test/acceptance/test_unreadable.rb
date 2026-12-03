# frozen_string_literal: true

require_relative '../dsl/dsl'

# A test file that does not parse cannot be compared: what parses of it is
# only part of the file. So it is reported as unreadable, once, and nothing
# else is said about it.
describe 'a test file that cannot be read' do
  include SlopbouncerDSL

  it 'is reported as unreadable, with where it stopped making sense' do
    given "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n    assert_equal 2, size\n  end\nend\n"
    change "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n"

    assert_equal [['whole file', 'unreadable']], flagged
    assert_includes findings.first['detail'], 'line'
  end

it 'is shown in red, as a check that has gone' do
  given "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n  end\nend\n"
  change "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n"

  assert_includes piped('--color'), "\e[31munreadable"
end

it 'is not reported once a change makes it parse again' do
  given "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n"
  change "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n  end\nend\n"

  assert_empty flagged
end
end

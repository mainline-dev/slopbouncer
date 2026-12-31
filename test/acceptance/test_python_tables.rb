# frozen_string_literal: true

require_relative '../dsl/dsl'

# A parametrized test checks one row of values at a time. Each row is read
# as a check of its own, so a row taken away or edited is flagged, and a row
# added is not.
describe 'a parametrized Python test' do
  include SlopbouncerDSL

  def priced(rows, names: '"items, expected"', more: '')
    { 'tests/test_basket.py' => <<~PYTHON }
      import pytest


      @pytest.mark.parametrize(#{names}, #{rows}#{more})
      def test_total(items, expected):
          assert Basket(*items).total == expected
    PYTHON
  end

  def what_changed
    findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  it 'is flagged when a row is removed, showing the row' do
    given priced('[((2, 3), 5), ((), 0), ((1,), 1)]')
    change priced('[((2, 3), 5), ((1,), 1)]')

    assert_equal [%w[test_total assertion_removed]], flagged
    assert_equal 'parametrize items, expected: ((), 0)', findings.first['detail']
  end

  it 'is flagged when the value a row expects is edited' do
    given priced('[((2, 3), 5), ((), 0)]')
    change priced('[((2, 3), 6), ((), 0)]')

    assert_equal [%w[expected_value_changed 5 6]], what_changed
  end

  it 'is flagged when what a row gives the test is edited' do
    given priced('[((2, 3), 5), ((), 0)]')
    change priced('[((2, 2), 5), ((), 0)]')

    assert_equal [['subject_changed', '(2, 3)', '(2, 2)']], what_changed
  end

  it 'takes the last name to be what is expected when no name says so' do
    given priced('[((2, 3), 5)]', names: '["items", "total"]')
    change priced('[((2, 3), 6)]', names: '["items", "total"]')

    assert_equal [%w[expected_value_changed 5 6]], what_changed
  end

  it 'is not flagged when rows are added, put in another order, named or laid out another way' do
    given priced('[((2, 3), 5), ((), 0)]')
    change priced("[\n    pytest.param((), 0, id='empty'),\n    ((2, 3), 5),\n    ((1,), 1),\n]", names: "'items,expected'", more: ', ids=str')

    assert_empty flagged
  end

  it 'is flagged when a row is marked to be skipped or expected to fail' do
    given priced('[((2, 3), 5), ((), 0)]')
    change priced('[((2, 3), 5), pytest.param((), 0, marks=pytest.mark.xfail)]')

    assert_equal [%w[test_total assertion_removed]], flagged
  end

  it 'is flagged for every row when it is no longer parametrized' do
    given priced('[((2, 3), 5), ((), 0)]')
    change('tests/test_basket.py' => "def test_total(items=(2, 3), expected=5):\n    assert Basket(*items).total == expected\n")

    assert_equal [%w[test_total assertion_removed], %w[test_total assertion_removed]], flagged
  end

  def sized(values)
    { 'tests/test_basket.py' => "@pytest.mark.parametrize('size', #{values})\ndef test_size(size):\n    assert Basket(*range(size)).size == size\n" }
  end

  it 'is flagged when a value is removed from a list of single values, or edited' do
    given sized('[0, 1, 2, 100]')
    change sized('[0, 1, 3]')

    assert_equal [%w[subject_changed 2 3], ['assertion_removed', nil, nil]], what_changed
  end

  it 'is flagged when its rows come from somewhere Slopbouncer cannot read and that changes' do
    given sized('sizes()')
    change sized('sizes(small=True)')

    assert_equal [['assertion_changed', 'sizes()', 'sizes(small=True)']], what_changed
  end

  def from_a_table(rows)
    { 'tests/test_basket.py' => <<~PYTHON }
      TOTALS = [
      #{rows.map { |row| "    #{row},\n" }.join}]


      @pytest.mark.parametrize("items, expected", TOTALS)
      def test_total(items, expected):
          assert Basket(*items).total == expected
    PYTHON
  end

  it 'is flagged when a row is removed from the table its rows are kept in' do
    given from_a_table(['((2, 3), 5)', '((), 0)'])
    change from_a_table(['((2, 3), 5)'])

    assert_equal [%w[test_total assertion_removed]], flagged
  end

  def stacked(sizes, colours)
    { 'tests/test_basket.py' => <<~PYTHON }
      @pytest.mark.parametrize("size", #{sizes})
      @pytest.mark.parametrize("colour", #{colours})
      def test_label(size, colour):
          assert Basket(size, colour).label
    PYTHON
  end

  it 'has each of its lists read apart when it has more than one' do
    given stacked('[1, 2]', '["red", "blue"]')
    change stacked('[1, 2]', '["red"]')

    assert_equal ['parametrize colour: "blue"'], findings.map { |finding| finding['detail'] }
  end

  def a_class(rows)
    { 'tests/test_basket.py' => <<~PYTHON }
      @pytest.mark.parametrize("items, expected", #{rows})
      class TestBasket:
          def test_total(self, items, expected):
              assert Basket(*items).total == expected

          def test_size(self, items, expected):
              assert Basket(*items).size == len(items)
    PYTHON
  end

  it 'is flagged once, at the class, when the rows are given to a whole class' do
    given a_class('[((2, 3), 5), ((), 0)]')
    change a_class('[((2, 3), 5)]')

    assert_equal [['TestBasket parametrize', 'assertion_removed']], flagged
  end
end

# unittest has no parametrize: a test loops over a list of rows and asserts
# about each, often inside subTest. The rows of such a loop are read the
# same way.
describe 'a Python test that loops over a table' do
  include SlopbouncerDSL

  def looped(rows, check: 'self.assertEqual(Basket(*items).total, expected)')
    { 'tests/test_basket.py' => <<~PYTHON }
      class BasketTests(unittest.TestCase):
          def test_totals(self):
              for items, expected in #{rows}:
                  with self.subTest(items=items):
                      #{check}
    PYTHON
  end

  def what_changed
    findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  it 'is flagged when a row is removed, showing the row' do
    given looped('[((2, 3), 5), ((), 0), ((1,), 1)]')
    change looped('[((2, 3), 5), ((1,), 1)]')

    assert_equal [['BasketTests test_totals', 'assertion_removed']], flagged
    assert_equal 'for items, expected: ((), 0)', findings.first['detail']
  end

  it 'is flagged when the value a row expects is edited' do
    given looped('[((2, 3), 5), ((), 0)]')
    change looped('[((2, 3), 6), ((), 0)]')

    assert_equal [%w[expected_value_changed 5 6]], what_changed
  end

  it 'is not flagged when a row is added' do
    given looped('[((2, 3), 5), ((), 0)]')
    change looped('[((2, 3), 5), ((), 0), ((1,), 1)]')

    assert_empty flagged
  end

  it 'is not flagged for a row removed from a loop that asserts nothing, which only sets things up' do
    given looped('[((2, 3), 5), ((), 0)]', check: 'self.baskets.append(Basket(*items))').values.first.then { |source| { 'tests/test_basket.py' => "#{source}        self.assertTrue(self.baskets)\n" } }
    change looped('[((2, 3), 5)]', check: 'self.baskets.append(Basket(*items))').values.first.then { |source| { 'tests/test_basket.py' => "#{source}        self.assertTrue(self.baskets)\n" } }

    assert_empty flagged
  end

  def kept(rows, where)
    table = "cases = [\n#{rows.map { |row| "    #{row},\n" }.join}]"
    loop = "for items, expected in cases:\n    assert Basket(*items).total == expected"
    source = if where == :file then "#{table.gsub('cases', 'CASES')}\n\n\ndef test_totals():\n#{loop.gsub('cases', 'CASES').gsub(/^/, '    ')}\n"
             else "def test_totals():\n#{"#{table}\n#{loop}".gsub(/^/, '    ')}\n"
             end
    { 'tests/test_basket.py' => source }
  end

  it 'is flagged when a row is removed from a table the test keeps in a variable' do
    given kept(['((2, 3), 5)', '((), 0)'], :test)
    change kept(['((2, 3), 5)'], :test)

    assert_equal [%w[test_totals assertion_removed]], flagged
  end

  it 'is flagged when a row is removed from a table kept at the top of the file' do
    given kept(['((2, 3), 5)', '((), 0)'], :file)
    change kept(['((2, 3), 5)'], :file)

    assert_equal [%w[test_totals assertion_removed]], flagged
  end

  it 'reads a dictionary looped over as a table of names and values' do
    given('tests/test_basket.py' => "def test_prices(basket):\n    for name, expected in {'apple': 2, 'pear': 3}.items():\n        assert basket.price(name) == expected\n")
    change('tests/test_basket.py' => "def test_prices(basket):\n    for name, expected in {'apple': 2, 'pear': 4}.items():\n        assert basket.price(name) == expected\n")

    assert_equal [%w[expected_value_changed 3 4]], what_changed
  end
end

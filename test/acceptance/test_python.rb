# frozen_string_literal: true

require_relative '../dsl/dsl'

# Python tests are read as Ruby tests are: a test is a function or method
# whose name starts with test, and what it asserts is compared before and
# after the change.
describe 'a Python test that got weaker' do
  include SlopbouncerDSL

  def basket_test(*lines, name: 'test_adds_up_the_items')
    { 'tests/test_basket.py' => "from shop import Basket\n\n\ndef #{name}():\n#{lines.map { |line| "    #{line}\n" }.join}" }
  end

  it 'is flagged when an assert is removed from it' do
    given basket_test('basket = Basket(2, 3)', 'assert basket.total == 5', 'assert basket.size == 2')
    change basket_test('basket = Basket(2, 3)', 'assert basket.total == 5')

    assert_equal [%w[test_adds_up_the_items assertion_removed]], flagged
    assert_equal 'assert basket.size == 2', findings.first['detail']
  end

  it 'is not flagged when a test is added along with new code' do
    given basket_test('assert Basket(2, 3).total == 5').merge('shop.py' => "class Basket:\n    pass\n")
    change('tests/test_basket.py' => <<~PYTHON, 'shop.py' => "class Basket:\n    def empty(self):\n        return True\n")
      from shop import Basket


      def test_adds_up_the_items():
          assert Basket(2, 3).total == 5


      def test_starts_empty():
          assert Basket().empty()
    PYTHON

    assert_empty flagged
  end

  it 'is flagged when the value it expects is edited' do
    given basket_test('assert Basket(2, 3).total == 5')
    change basket_test('assert Basket(2, 3).total == 6')

    assert_equal [%w[test_adds_up_the_items expected_value_changed]], flagged
    assert_equal %w[5 6], findings.first.values_at('before', 'after')
  end

  it 'is flagged when the thing it checks is edited' do
    given basket_test('assert basket.total == 5')
    change basket_test('assert basket.size == 5')

    assert_equal [%w[test_adds_up_the_items subject_changed]], flagged
    assert_equal %w[basket.total basket.size], findings.first.values_at('before', 'after')
  end

  it 'is flagged when it is deleted' do
    given basket_test('assert Basket(2, 3).total == 5')
    change('tests/test_basket.py' => "from shop import Basket\n")

    assert_equal [%w[test_adds_up_the_items test_deleted]], flagged
  end

  it 'is flagged when its whole file is deleted' do
    given basket_test('assert Basket(2, 3).total == 5')
    change('tests/test_basket.py' => nil)

    assert_equal [%w[test_adds_up_the_items test_deleted]], flagged
  end

  it 'is flagged when it is left with no assertions at all' do
    given basket_test('assert Basket(2, 3).total == 5')
    change basket_test('Basket(2, 3).total')

    assert_equal [%w[test_adds_up_the_items assertion_removed], %w[test_adds_up_the_items no_assertions]], flagged
  end

  it 'is flagged for the assertion it lost when one kind of check is swapped for another' do
    given basket_test('assert Basket(2, 3).items == [2, 3]')
    change basket_test('assert Basket(2, 3).items')

    assert_equal [%w[test_adds_up_the_items assertion_removed]], flagged
  end

  it 'is not flagged when nothing about its assertions changes' do
    given basket_test('basket = Basket(2, 3)', 'assert basket.total == 5')
    change basket_test('basket = Basket(2, 3, currency="AUD")', 'assert basket.total == 5')

    assert_empty flagged
  end

  it 'is not flagged for being renamed when its body stays the same' do
    given basket_test('basket = Basket(2, 3)', 'assert basket.total == 5')
    change basket_test('basket = Basket(2, 3)', 'assert basket.total == 5', name: 'test_totals_what_is_in_it')

    assert_empty flagged
  end

  it 'is still checked when it is renamed and weakened at once' do
    given basket_test('assert Basket(2, 3).total == 5', 'assert Basket(2, 3).size == 2')
    change basket_test('assert Basket(2, 3).total == 5', name: 'test_totals_what_is_in_it')

    assert_equal [%w[test_totals_what_is_in_it assertion_removed]], flagged
  end

  it 'is not flagged for being moved to another file' do
    given basket_test('assert Basket(2, 3).total == 5')
    move 'tests/test_basket.py', 'tests/shop/test_basket.py'

    assert_empty flagged
  end
end

# Some Python tests assert nothing on purpose: they pass when the code
# runs without raising. Such a test is flagged when a change touches what
# it runs, and not when it touches only what it sets up first.
describe 'a Python test that asserts nothing' do
  include SlopbouncerDSL

  def smoke_test(*lines)
    { 'tests/test_basket.py' => "def test_pays(till):\n#{lines.map { |line| "    #{line}\n" }.join}" }
  end

  it 'is flagged when a call it makes is edited' do
    given smoke_test('basket = Basket(2, 3)', 'basket.pay(till)')
    change smoke_test('basket = Basket(2, 3)', 'basket.pay(till, tip=1)')

    assert_equal [%w[test_pays no_assertions]], flagged
  end

  it 'is not flagged when only a line that sets something up is edited' do
    given smoke_test('basket = Basket(2, 3)', 'basket.pay(till)')
    change smoke_test('basket = Basket(2, 3, currency="AUD")', 'basket.pay(till)')

    assert_empty flagged
  end

  it 'is read as asserting when it runs something under a block that must raise, or must not' do
    given smoke_test('with raises_declined(match="no funds"):', '    basket.pay(till)', 'with does_not_raise():', '    basket.open()')
    change smoke_test('with raises_declined(match="funds"):', '    basket.pay(till)')

    assert_equal [%w[test_pays assertion_changed], %w[test_pays assertion_removed]], flagged
  end
end

describe 'what Slopbouncer leaves alone in Python' do
  include SlopbouncerDSL

  it 'takes no notice of Python files that are not tests' do
    given('shop/basket.py' => "def total(items):\n    assert items\n    return sum(items)\n")
    change('shop/basket.py' => "def total(items):\n    return sum(items)\n")

    assert_empty flagged
  end
end

# frozen_string_literal: true

require_relative '../dsl/dsl'

# A Python test can assert through a function of the project's own, as in
# assert paid(order), or through a fixture that gives it what to expect, as
# in assert basket.total == total where total comes from conftest.py. When
# the helper or the fixture changes, every test that asserts through it
# checks something different, though none of them changed. A fixture that
# only sets up the thing a test checks is set-up, and is left alone.
describe 'a Python helper that tests assert through' do
  include SlopbouncerDSL

  def checks(body)
    { 'tests/checks.py' => "def paid(order):\n    \"\"\"Whether it was paid.\"\"\"\n    #{body}\n" }
  end

  def order_tests
    tests = %w[card cash voucher].map { |way| "def test_paid_by_#{way}(order):\n    assert paid(order)\n" }
    { 'tests/test_order.py' => "from .checks import paid\n\n\n#{tests.join("\n\n")}" }
  end

  it 'is flagged once when it changes, saying how many tests assert through it' do
    given checks("return order.status == 'paid'").merge(order_tests)
    change checks('return True')

    assert_equal [%w[paid helper_changed]], flagged
    assert_includes findings.first['detail'], '3 tests'
    assert_equal 'tests/checks.py', findings.first['file']
  end

  it 'is not flagged when it changes and no assertion calls it' do
    given('tests/orders.py' => "def an_order():\n    return Order(total=5)\n",
      'tests/test_order.py' => "def test_adds_up():\n    order = an_order()\n    assert order.total == 5\n")
    change('tests/orders.py' => "def an_order():\n    return Order(total=6)\n")

    assert_empty flagged
  end

  it 'is not flagged when it is only reformatted, described or given types' do
    given checks("return order.status == 'paid'").merge(order_tests)
    change('tests/checks.py' => "def paid(order: Order) -> bool:\n    \"\"\"Whether the order was paid for.\"\"\"\n    return (\n        order.status == \"paid\"\n    )\n")

    assert_empty flagged
  end

  def fixtures(basket: 'Basket(2, 3)', total: '5')
    { 'tests/conftest.py' => "import pytest\n\n\n@pytest.fixture\ndef basket():\n    return #{basket}\n\n\n" \
                             "@pytest.fixture\ndef total():\n    return #{total}\n\n\n@pytest.fixture\ndef sees_total():\n    return lambda basket: #{total}\n" }
  end

  def basket_tests
    { 'tests/test_basket.py' => "def test_total(basket, total):\n    assert basket.total == total\n\n\ndef test_twice(basket, total):\n    assert basket.twice == total * 2\n",
      'tests/test_till.py' => "def test_charges(basket, sees_total):\n    assert sees_total(basket)\n" }
  end

  it 'is flagged when it is a fixture that gives tests what they expect, or what they check with' do
    given fixtures.merge(basket_tests)
    change fixtures(total: '6')

    assert_equal [%w[total helper_changed], %w[sees_total helper_changed]], flagged
    assert_includes findings.first['detail'], '2 tests'
    assert_equal 'tests/conftest.py', findings.first['file']
  end

  it 'is not flagged when it is a fixture that only sets up what tests check' do
    given fixtures.merge(basket_tests)
    change fixtures(basket: 'Basket(2, 3, currency="AUD")')

    assert_empty flagged
  end

  it 'is flagged when it is a fixture in the test file itself' do
    given('tests/test_basket.py' => "@pytest.fixture\ndef total():\n    return 5\n\n\ndef test_total(basket, total):\n    assert basket.total == total\n")
    change('tests/test_basket.py' => "@pytest.fixture\ndef total():\n    return 6\n\n\ndef test_total(basket, total):\n    assert basket.total == total\n")

    assert_equal [%w[total helper_changed]], flagged
  end
end

# A function in a test file that makes assertions is a helper the tests
# check through, so a call to it is read as an assertion without the
# project having to name it.
describe 'a Python test that asserts through a function in its own file' do
  include SlopbouncerDSL

  def basket_tests(*lines, check: 'assert basket.total == total')
    { 'tests/test_basket.py' => <<~PYTHON }
      def check_total(basket, total):
          #{check}


      class TestBasket:
          def sees_size(self, size):
              self.check_size(size)

          def check_size(self, size):
              assert self.basket.size == size

          def test_adds_up(self, basket):
      #{lines.map { |line| "        #{line}\n" }.join}
    PYTHON
  end

  it 'is flagged when a value it passes the function is edited' do
    given basket_tests('check_total(basket, 5)')
    change basket_tests('check_total(basket, 6)')

    assert_equal [['assertion_changed', '5', '6']], findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  it 'is flagged when its call to the function is removed' do
    given basket_tests('check_total(basket, 5)', 'self.sees_size(2)')
    change basket_tests('check_total(basket, 5)')

    assert_equal [['TestBasket test_adds_up', 'assertion_removed']], flagged
    assert_equal 'self.sees_size(2)', findings.first['detail']
  end

  it 'is not said to assert nothing when its other lines change' do
    given basket_tests('basket.add(1)', 'check_total(basket, 5)')
    change basket_tests('basket.add(2)', 'check_total(basket, 5)')

    assert_empty flagged
  end

  it 'has the function flagged when what the function asserts changes' do
    given basket_tests('check_total(basket, 5)')
    change basket_tests('check_total(basket, 5)', check: 'assert basket.total >= total')

    assert_equal [%w[check_total helper_changed]], flagged
    assert_includes findings.first['detail'], '1 test asserts'
  end
end

describe 'a Python helper that was only tidied' do
  include SlopbouncerDSL

  def checks(check)
    { 'tests/test_order.py' => <<~PYTHON }
      class OrderTests(unittest.TestCase):
          def assertPaid(self, order):
              #{check}

          def test_paid_by_card(self):
              self.assertPaid(self.order)
    PYTHON
  end

  it 'is not flagged when the assertion in it is written another way that makes the same check' do
    given checks("self.assertEquals(order.status, 'paid')")
    change checks('assert order.status == "paid"')

    assert_empty flagged
  end

  it 'is flagged when the assertion in it expects something else' do
    given checks("self.assertEquals(order.status, 'paid')")
    change checks("self.assertEqual(order.status, 'sent')")

    assert_equal [%w[assertPaid helper_changed]], flagged
  end
end

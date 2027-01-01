# frozen_string_literal: true

require_relative '../dsl/dsl'

# A test can be rewritten without changing what it checks: by a formatter,
# by a tool that modernises old Python, by a person renaming a variable or
# moving from unittest to pytest. None of that is flagged.
describe 'a Python test that was only tidied' do
  include SlopbouncerDSL

  # One test for each piece of code, numbered.
  def basket_tests(bodies, top: '')
    tests = bodies.each_with_index.map { |body, place| "def test_#{place}(basket, till):\n    #{body}\n" }
    { 'tests/test_basket.py' => "import pytest\n#{top}\n\n#{tests.join("\n\n")}" }
  end

  def modernised
    [
      ['assert basket.label == "{0} of {1}".format(count, total)', 'assert basket.label == "{} of {}".format(count, total)'],
      ['assert basket.label == "{} of {}".format(count, total)', 'assert basket.label == f"{count} of {total}"'],
      ['assert basket.label == "%s of %s" % (count, total)', 'assert basket.label == "{} of {}".format(count, total)'],
      ['assert basket.label == "%s items" % count', 'assert basket.label == f"{count} items"'],
      ['assert basket.label == "{name} is empty".format(name=name)', 'assert basket.label == f"{name} is empty"'],
      ['assert basket.label == "Basket " + name + " is empty"', 'assert basket.label == f"Basket {name} is empty"'],
      ['assert basket.raw == basket.label.encode("utf-8")', 'assert basket.raw == basket.label.encode()'],
      ['assert basket.raw == "gift".encode("utf-8")', 'assert basket.raw == b"gift"'],
      ['assert basket.prices == dict()', 'assert basket.prices == {}'],
      ['assert basket.items == list()', 'assert basket.items == []'],
      ['assert basket.kinds == set(["gift", "plain"])', 'assert basket.kinds == {"gift", "plain"}'],
      ['assert basket.prices == dict(apple=2)', 'assert basket.prices == {"apple": 2}'],
      ['assert basket.name == str("gift")', 'assert basket.name == "gift"'],
      ['with pytest.raises(IOError): basket.save()', 'with pytest.raises(OSError): basket.save()'],
      ['assert basket.paid == True', 'assert basket.paid is True'],
      ['assert type(basket.total) == int', 'assert type(basket.total) is int'],
      ['assert "apple" in basket.prices.keys()', 'assert "apple" in basket.prices'],
      ['assert basket.prices.has_key("apple")', 'assert "apple" in basket.prices'],
      ['assert basket.total() == 5', 'assert await basket.total() == 5'],
      ['assert self.basket.total == 5', 'assert basket.total == 5'],
      ['self.assertRegex(basket.label, r"\d+")', 'assert re.search(r"\d+", basket.label)'],
      ['assert super(TestBasket, self).total() == 5', 'assert super().total() == 5'],
      ['with pytest.raises(Declined): basket.pay()', 'with pytest.raises(Declined, match="no funds"): basket.pay()'],
      ['assert basket.name == u("gift")', 'assert basket.name == "gift"'],
      ['assert basket.raw == b("gift")', 'assert basket.raw == b"gift"'],
      ['assert basket.label == "%s items" % str(count)', 'assert basket.label == f"{count} items"'],
      ['assert basket.paid_at < datetime.now(timezone.utc)', 'assert basket.paid_at < datetime.now(datetime.UTC)'],
      ['assert False, "not reached"', 'pytest.fail("not reached")'],
      ['assert basket.prices == dict((item.name, item.price) for item in basket.items)', 'assert basket.prices == {item.name: item.price for item in basket.items}'],
      ['assert basket.names == set([item.name for item in basket.items])', 'assert basket.names == {item.name for item in basket.items}'],
      ["with pytest.raises(Declined):\n        raise Declined()", "with pytest.raises(Declined):\n        raise Declined"],
      ["with pytest.raises(Declined):\n        paid = basket.pay(card)", "with pytest.raises(Declined):\n        basket.pay(card)"],
      ['pytest.raises(Declined, "basket.pay(card)")', "with pytest.raises(Declined):\n        basket.pay(card)"],
      ["with pytest.raises(Declined) as e:\n        basket.pay(card)\n        assert 'funds' in str(e.value)",
       "with pytest.raises(Declined) as e:\n        basket.pay(card)\n    assert 'funds' in str(e.value)"],
      ["cases = [(2, 5), (3, 6)]  # type: List[Tuple[int, int]]\n    for size, total in cases:\n        assert basket.grow(size) == total",
       "cases: List[Tuple[int, int]] = [(2, 5), (3, 6)]\n    for size, total in cases:\n        assert basket.grow(size) == total"]
    ]
  end

  it 'is not flagged for what a tool that modernises Python does to it' do
    given basket_tests(modernised.map(&:first))
    change basket_tests(modernised.map(&:last))

    assert_empty flagged
  end

  def renamed
    [
      ["response = till.charge(5)\n    assert response.ok", "charged = till.charge(5)\n    assert charged.ok"],
      ["assert till.charge(5).ok\n    assert till.charge(5).amount == 5", "charged = till.charge(5)\n    assert charged.ok\n    assert charged.amount == 5"],
      ["total = basket.total\n    assert total == 5", 'assert basket.total == 5'],
      ["with pytest.raises(Declined) as e:\n        basket.pay()\n    assert 'funds' in str(e.value)",
       "with pytest.raises(Declined) as excinfo:\n        basket.pay()\n    assert 'funds' in str(excinfo.value)"],
      ["first, second = basket.split()\n    assert first.total == 2", "one, two = basket.split()\n    assert one.total == 2"],
      ["for item in basket.items:\n        assert item.price > 0", "for each in basket.items:\n        assert each.price > 0"],
      ["rv = till.charge(5)\n    assert rv.ok\n    rv = till.refund(5)\n    assert rv.ok",
       "charged = till.charge(5)\n    assert charged.ok\n    refunded = till.refund(5)\n    assert refunded.ok"],
      ["assert till.charge(5).ok\n    assert till.refund(5).ok", "rv = till.charge(5)\n    assert rv.ok\n    rv = till.refund(5)\n    assert rv.ok"]
    ]
  end

  it 'is not flagged when a variable in it is renamed, pulled out or put back in line' do
    given basket_tests(renamed.map(&:first))
    change basket_tests(renamed.map(&:last))

    assert_empty flagged
  end

  it 'is flagged when a variable it checks is given something else to hold' do
    given basket_tests(["response = till.charge(5)\n    assert response.ok"])
    change basket_tests(["response = till.charge(5)\n    refunded = till.refund(5)\n    assert refunded.ok"])

    assert_equal [%w[test_0 subject_changed]], flagged
  end

  it 'is flagged once when a variable it sets twice is given something else the second time' do
    given basket_tests(["rv = till.charge(5)\n    assert rv == 5\n    rv = till.refund(5)\n    assert rv == 5"])
    change basket_tests(["rv = till.charge(5)\n    assert rv == 5\n    rv = till.refund(6)\n    assert rv == 5"])

    assert_equal [['subject_changed', 'till.refund(5)', 'till.refund(6)']], findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  it 'is not flagged when what it imports is given another name' do
    given basket_tests(['assert B(2, 3).total == 5', 'assert money.round(5.0) == 5'], top: "from shop import Basket as B\nimport shop.money as money")
    change basket_tests(['assert Basket(2, 3).total == 5', 'assert cash.round(5.0) == 5'], top: "from shop import Basket\nimport shop.money as cash")

    assert_empty flagged
  end

  def priced(names, takes, expected)
    { 'tests/test_basket.py' => <<~PYTHON }
      @pytest.mark.parametrize(#{names}, [((2, 3), 5), ((), 0)])
      def test_total(#{takes}):
          assert Basket(*items).total == #{expected}
    PYTHON
  end

  it 'is not flagged when a column of its rows is renamed' do
    given priced('"items, expected"', 'items, expected', 'expected')
    change priced('("items", "total")', 'items, total', 'total')

    assert_empty flagged
  end

  it 'is not flagged when it adds a call that only sounds like a skip' do
    given basket_tests(['assert basket.total == 5'])
    change basket_tests(["basket.stream.skip(4)\n    assert basket.total == 5"])

    assert_empty flagged
  end

  def unittest_style
    <<~PYTHON
      import unittest


      class BasketTests(unittest.TestCase):
          def test_total(self):
              """It adds up."""
              basket = Basket(2, 3)
              self.assertEqual(basket.total, 5)
              self.assertIn('apple', basket.names)

          def test_declined(self):
              with self.assertRaises(Declined):
                  self.basket.pay()
              self.assertTrue(self.basket.empty)
    PYTHON
  end

  def pytest_style(size: '')
    <<~PYTHON
      import pytest


      def test_total():
          basket = Basket(2, 3)
          assert basket.total == 5
          assert "apple" in basket.names


      def test_declined(basket):
          with pytest.raises(Declined):
              basket.pay()
          #{size}
    PYTHON
  end

  it 'is not flagged when it moves from unittest to pytest, out of its class, with the same checks' do
    given('tests/test_basket.py' => unittest_style)
    change('tests/test_basket.py' => pytest_style(size: 'assert basket.empty'))

    assert_empty flagged
  end

  it 'is flagged for a check it loses on the way from unittest to pytest' do
    given('tests/test_basket.py' => unittest_style)
    change('tests/test_basket.py' => pytest_style)

    assert_equal [%w[test_declined assertion_removed]], flagged
  end
end

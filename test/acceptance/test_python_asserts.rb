# frozen_string_literal: true

require_relative '../dsl/dsl'

# pytest checks with a plain assert statement. What it compares, and with
# what, is read out of the expression: in assert basket.total == 5 the
# thing checked is basket.total and the value expected is 5.
describe 'an edited Python assert' do
  include SlopbouncerDSL

  # One test for each line, numbered.
  def basket_tests(lines)
    tests = lines.each_with_index.map { |line, place| "def test_#{place}(basket):\n    #{line}\n" }
    { 'tests/test_basket.py' => "import pytest\n\n\n#{tests.join("\n\n")}" }
  end

  def edits
    [
      ['assert basket.total == 5', 'assert basket.size == 5', 'subject_changed'],
      ['assert basket.total == 5', 'assert basket.total == 6', 'expected_value_changed'],
      ['assert 5 == basket.total', 'assert 6 == basket.total', 'expected_value_changed'],
      ['assert 5 == basket.total', 'assert 5 == basket.size', 'subject_changed'],
      ['assert basket.total != 0', 'assert basket.total != 1', 'expected_value_changed'],
      ['assert basket.total == expected', 'assert basket.total == wanted', 'expected_value_changed'],
      ['assert basket.total == LIMIT', 'assert basket.size == LIMIT', 'subject_changed'],
      ['assert "apple" in basket.names', 'assert "pear" in basket.names', 'expected_value_changed'],
      ['assert "apple" in basket.names', 'assert "apple" in basket.labels', 'subject_changed'],
      ['assert "apple" not in basket.names', 'assert "pear" not in basket.names', 'expected_value_changed'],
      ['assert basket.kind in ("gift", "plain")', 'assert basket.kind in ("gift",)', 'expected_value_changed'],
      ['assert basket.kind in ("gift", "plain")', 'assert basket.sort in ("gift", "plain")', 'subject_changed'],
      ['assert basket.owner is None', 'assert basket.buyer is None', 'subject_changed'],
      ['assert basket.owner is not None', 'assert basket.buyer is not None', 'subject_changed'],
      ['assert not basket.empty', 'assert not basket.full', 'subject_changed'],
      ['assert basket.paid', 'assert basket.sent', 'subject_changed'],
      ['assert basket.paid()', 'assert basket.sent()', 'subject_changed'],
      ['assert isinstance(basket.total, int)', 'assert isinstance(basket.size, int)', 'subject_changed'],
      ['assert isinstance(basket.total, int)', 'assert isinstance(basket.total, float)', 'expected_value_changed'],
      ['assert not isinstance(basket.total, str)', 'assert not isinstance(basket.total, bytes)', 'expected_value_changed'],
      ['assert hasattr(basket, "total")', 'assert hasattr(basket, "size")', 'expected_value_changed'],
      ['assert 0 < basket.total < 10', 'assert 0 < basket.total < 20', 'expected_value_changed'],
      ['assert 0 < basket.total < 10', 'assert 0 < basket.size < 10', 'subject_changed'],
      ['assert len(basket.items) == 2', 'assert len(basket.items) == 3', 'expected_value_changed'],
      ['assert basket.total == pytest.approx(5.0)', 'assert basket.total == pytest.approx(6.0)', 'expected_value_changed'],
      ['assert basket.name.startswith("gift")', 'assert basket.name.startswith("plain")', 'expected_value_changed'],
      ['assert basket.name.startswith("gift")', 'assert basket.label.startswith("gift")', 'subject_changed'],
      ['assert basket.total > 0 and basket.size > 0', 'assert basket.total > 0', 'assertion_removed'],
      ['assert basket.total == 5, "adds up"', 'assert basket.total == 6, "adds up"', 'expected_value_changed']
    ]
  end

  it 'names the side that changed for each shape of assert' do
    given basket_tests(edits.map(&:first))
    change basket_tests(edits.map { |edit| edit[1] })
    expected = edits.each_with_index.map { |edit, place| ["test_#{place}", edit.last] }

    assert_equal expected, flagged.sort_by { |name, _| name[/\d+/].to_i }
  end

  it 'shows the value before and after' do
    given basket_tests(['assert basket.total == pytest.approx(5.0)', 'assert "apple" in basket.names'])
    change basket_tests(['assert basket.total == pytest.approx(6.0)', 'assert "apple" in basket.labels'])

    assert_equal [['pytest.approx(5.0)', 'pytest.approx(6.0)'], %w[basket.names basket.labels]],
      findings.map { |finding| finding.values_at('before', 'after') }
  end

  # Turned into another kind of check. One still about the same thing, and
  # given as much to hold it to, is an assertion changed. One given less is
  # an assertion removed.
  def swaps
    [
      ['assert basket.total == 5', 'assert basket.total != 5', 'assertion_changed'],
      ['assert basket.total > 0', 'assert basket.total >= 0', 'assertion_changed'],
      ['assert basket.owner is None', 'assert basket.owner is not None', 'assertion_changed'],
      ['assert "apple" in basket.names', 'assert "apple" not in basket.names', 'assertion_changed'],
      ['assert basket.paid', 'assert not basket.paid', 'assertion_changed'],
      ['assert basket.total == 5', 'assert basket.total', 'assertion_removed'],
      ['assert basket.total is True', 'assert basket.total', 'assertion_removed']
    ]
  end

  it 'is flagged as changed or as removed when it is turned into another kind of check' do
    given basket_tests(swaps.map(&:first))
    change basket_tests(swaps.map { |swap| swap[1] })

    assert_equal swaps.each_with_index.map { |swap, place| ["test_#{place}", swap.last] }, flagged.sort_by { |name, _| name[/\d+/].to_i }
  end

  # The same check written another way. None of these changes what a test
  # checks, so none is flagged.
  def rewrites
    [
      ['assert basket.name == "gift"', "assert basket.name == 'gift'"],
      ['assert basket.name == "gift"', 'assert basket.name == u"gift"'],
      ['assert basket.name == "a gift"', 'assert basket.name == "a " "gift"'],
      ['assert basket.pattern == "\\\\d+"', 'assert basket.pattern == r"\\d+"'],
      ['assert basket.total == 5', 'assert (basket.total == 5)'],
      ['assert basket.total == 5', "assert basket.total == (\n        5\n    )"],
      ['assert basket.total == 5', 'assert basket.total == 5  # the two and the three'],
      ['assert basket.total == 5', 'assert basket.total == 5, "adds up"'],
      ['assert basket.total == 5, "adds up"', 'assert basket.total == 5, "totals what is in it"'],
      ['assert basket.total == 5', 'assert 5 == basket.total'],
      ['assert basket.total != 5', 'assert not basket.total == 5'],
      ['assert basket.owner is not None', 'assert not basket.owner is None'],
      ['assert "apple" not in basket.names', 'assert not "apple" in basket.names'],
      ['assert basket.owner == None', 'assert basket.owner is None'],
      ['assert basket.owner != None', 'assert basket.owner is not None'],
      ['assert basket.total == 1000', 'assert basket.total == 1_000'],
      ['assert basket.total == 1.50', 'assert basket.total == 1.5'],
      ['assert basket.items == [2, 3]', "assert basket.items == [\n        2,\n        3,\n    ]"],
      ['assert basket.prices == {"apple": 2}', "assert basket.prices == {'apple': 2,}"],
      ['assert basket.label == "%d items" % 2', "assert basket.label == '%d items' % 2"],
      ['assert basket.label == f"{count} items"', "assert basket.label == f'{count} items'"],
      ['assert basket.label == f"{names["first"]} items"', %q(assert basket.label == f"{names['first']} items")],
      ['total: int = basket.total; assert total == 5', 'total = basket.total; assert total == 5'],
      ['assert basket.total == 5 and basket.size == 2', "assert basket.total == 5\n    assert basket.size == 2"]
    ]
  end

  it 'is not flagged when it is the same check written another way' do
    given basket_tests(rewrites.map(&:first))
    change basket_tests(rewrites.map(&:last))

    assert_empty flagged
  end
end

describe 'a Python test in a class' do
  include SlopbouncerDSL

  def classes(total)
    { 'tests/test_basket.py' => <<~PYTHON }
      import unittest


      class TestBasket:
          def test_total(self, basket):
              assert basket.total == #{total}

          class TestWhenEmpty:
              def test_total(self):
                  assert Basket().total == #{total - 5}

          async def test_total_later(self, basket):
              assert await basket.total_later() == #{total}


      class BasketTests(unittest.TestCase):
          def test_total(self):
              assert self.basket.total == #{total}

          def helper(self):
              assert self.basket.total == #{total}


      if unittest:
          def test_total():
              assert Basket(2, 3).total == #{total}
    PYTHON
  end

  it 'is named after its class, and a function in a class that is not a test is not one' do
    given classes(5)
    change classes(6)

    assert_equal ['TestBasket test_total', 'TestBasket TestWhenEmpty test_total', 'TestBasket test_total_later',
                  'BasketTests test_total', 'test_total'].map { |name| [name, 'expected_value_changed'] }, flagged
  end

  it 'is deleted when its class is' do
    given classes(5)
    change('tests/test_basket.py' => classes(5).values.first.sub(/^class BasketTests.*?\n\n\n/m, ''))

    assert_equal [['BasketTests test_total', 'test_deleted']], flagged
  end

  it 'is not flagged when it is moved into a class with its body as it was' do
    given('tests/test_basket.py' => "def test_total(basket):\n    assert basket.total == 5\n")
    change('tests/test_basket.py' => "class TestBasket:\n    def test_total(self, basket):\n        assert basket.total == 5\n")

    assert_empty flagged
  end
end

# Python tests often set result and expected first and assert on the two
# names. A name an assertion is given whole is read as what the test set it
# to, so an edit to that line is an edit to the assertion.
describe 'a Python assertion about variables the test sets' do
  include SlopbouncerDSL

  def frame_test(result: 'frame.groupby("kind").sum()', expected: 'DataFrame({"total": [5]})', frame: 'DataFrame(prices)')
    { 'tests/test_frame.py' => <<~PYTHON }
      def test_sums_by_kind(prices):
          frame = #{frame}
          result = #{result}
          expected = #{expected}
          tm.assert_frame_equal(result, expected)
          assert len(frame.columns) == 2
    PYTHON
  end

  def edited
    findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  it 'is flagged when what it expects is set to something else' do
    given frame_test
    change frame_test(expected: 'DataFrame({"total": [6]})')

    assert_equal [['expected_value_changed', 'DataFrame({"total": [5]})', 'DataFrame({"total": [6]})']], edited
  end

  it 'is flagged when the thing it checks is set to something else' do
    given frame_test
    change frame_test(result: 'frame.groupby("kind").mean()')

    assert_equal [['subject_changed', 'frame.groupby("kind").sum()', 'frame.groupby("kind").mean()']], edited
  end

  it 'is not flagged when what changes only sets up the thing it checks' do
    given frame_test
    change frame_test(frame: 'DataFrame(prices, copy=True)')

    assert_empty flagged
  end

  it 'is not flagged when the variables are renamed or done away with' do
    given frame_test
    change('tests/test_frame.py' => <<~PYTHON)
      def test_sums_by_kind(prices):
          frame = DataFrame(prices)
          summed = frame.groupby("kind").sum()
          tm.assert_frame_equal(summed, DataFrame({"total": [5]}))
          assert len(frame.columns) == 2
    PYTHON

    assert_empty flagged
  end
end

# What a block that must raise does is the thing the check is about.
describe 'a Python check that something raises' do
  include SlopbouncerDSL

  def paying(*lines)
    { 'tests/test_basket.py' => "def test_declined(basket):\n#{lines.map { |line| "    #{line}\n" }.join}" }
  end

  it 'is flagged when what must raise is edited' do
    given paying('with pytest.raises(Declined):', '    basket.pay(card)')
    change paying('with pytest.raises(Declined):', '    basket.pay(cash)')

    assert_equal [['subject_changed', 'basket.pay(card)', 'basket.pay(cash)']], findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  it 'is not flagged when the block becomes a call, or the call a block' do
    given paying('with self.assertRaises(Declined):', '    basket.pay(card)')
    change paying('self.assertRaises(Declined, basket.pay, card)')

    assert_empty flagged
  end

  it 'is not flagged when a line is added round what must raise' do
    given paying('with pytest.raises(Declined):', '    basket.pay(card)')
    change paying('basket.open()', 'with pytest.raises(Declined):', '    basket.pay(card)', 'basket.close()')

    assert_empty flagged
  end
end

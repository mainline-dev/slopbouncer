# frozen_string_literal: true

require_relative '../dsl/dsl'

# unittest checks by calling a method of the test case, such as
# self.assertEqual(basket.total, 5). Each is read as the check it makes, so
# assertEqual(total, 5), its old name assertEquals(total, 5) and pytest's
# assert total == 5 are one check written three ways.
describe 'a unittest test that got weaker' do
  include SlopbouncerDSL

  # One test for each line, numbered.
  def basket_tests(lines)
    tests = lines.each_with_index.map { |line, place| "    def test_#{place}(self):\n        #{line}\n" }
    { 'tests/test_basket.py' => "import unittest\n\n\nclass BasketTests(unittest.TestCase):\n#{tests.join("\n")}" }
  end

  def numbered(rule, count)
    Array.new(count) { |place| ["BasketTests test_#{place}", rule] }
  end

  def flagged_in_order
    flagged.sort_by { |name, _| name[/\d+/].to_i }
  end

  it 'is flagged when an assertion is removed from it' do
    given basket_tests(["self.assertEqual(self.basket.total, 5)\n        self.assertEqual(self.basket.size, 2)"])
    change basket_tests(['self.assertEqual(self.basket.total, 5)'])

    assert_equal [['BasketTests test_0', 'assertion_removed']], flagged
    assert_equal 'self.assertEqual(self.basket.size, 2)', findings.first['detail']
  end

  def edits
    [
      ['self.assertEqual(basket.total, 5)', 'self.assertEqual(basket.size, 5)', 'subject_changed'],
      ['self.assertEqual(basket.total, 5)', 'self.assertEqual(basket.total, 6)', 'expected_value_changed'],
      ['self.assertEqual(5, basket.total)', 'self.assertEqual(6, basket.total)', 'expected_value_changed'],
      ['self.assertEqual(5, basket.total)', 'self.assertEqual(5, basket.size)', 'subject_changed'],
      ['self.assertNotEqual(basket.total, 0)', 'self.assertNotEqual(basket.total, 1)', 'expected_value_changed'],
      ['self.assertTrue(basket.paid)', 'self.assertTrue(basket.sent)', 'subject_changed'],
      ['self.assertFalse(basket.empty)', 'self.assertFalse(basket.full)', 'subject_changed'],
      ['self.assertIs(basket.owner, owner)', 'self.assertIs(basket.owner, buyer)', 'expected_value_changed'],
      ['self.assertIsNone(basket.owner)', 'self.assertIsNone(basket.buyer)', 'subject_changed'],
      ['self.assertIsNotNone(basket.owner)', 'self.assertIsNotNone(basket.buyer)', 'subject_changed'],
      ['self.assertIn("apple", basket.names)', 'self.assertIn("pear", basket.names)', 'expected_value_changed'],
      ['self.assertIn("apple", basket.names)', 'self.assertIn("apple", basket.labels)', 'subject_changed'],
      ['self.assertNotIn("apple", basket.names)', 'self.assertNotIn("pear", basket.names)', 'expected_value_changed'],
      ['self.assertIsInstance(basket.total, int)', 'self.assertIsInstance(basket.total, float)', 'expected_value_changed'],
      ['self.assertIsInstance(basket.total, int)', 'self.assertIsInstance(basket.size, int)', 'subject_changed'],
      ['self.assertGreater(basket.total, 0)', 'self.assertGreater(basket.total, 1)', 'expected_value_changed'],
      ['self.assertLessEqual(basket.total, 10)', 'self.assertLessEqual(basket.size, 10)', 'subject_changed'],
      ['self.assertAlmostEqual(basket.total, 5.0)', 'self.assertAlmostEqual(basket.total, 6.0)', 'expected_value_changed'],
      ['self.assertAlmostEqual(basket.total, 5.0)', 'self.assertAlmostEqual(basket.subtotal, 5.0)', 'subject_changed'],
      ['self.assertAlmostEqual(basket.total, 5.0, places=2)', 'self.assertAlmostEqual(basket.total, 5.0, places=1)', 'expected_value_changed'],
      ['self.assertRegex(basket.label, r"\d+ items")', 'self.assertRegex(basket.label, r"items")', 'expected_value_changed'],
      ['self.assertRegex(basket.label, r"\d+ items")', 'self.assertRegex(basket.name, r"\d+ items")', 'subject_changed'],
      ['self.assertCountEqual(basket.items, [2, 3])', 'self.assertCountEqual(basket.items, [2])', 'expected_value_changed'],
      ['self.assertDictEqual(basket.prices, {"apple": 2})', 'self.assertDictEqual(basket.prices, {"apple": 3})', 'expected_value_changed'],
      ['with self.assertRaises(Declined): basket.pay()', 'with self.assertRaises(Refused): basket.pay()', 'expected_value_changed'],
      ['self.assertRaises(Declined, basket.pay)', 'self.assertRaises(Refused, basket.pay)', 'expected_value_changed'],
      ['with self.assertRaisesRegex(Declined, "no funds"): basket.pay()', 'with self.assertRaisesRegex(Declined, "funds"): basket.pay()', 'expected_value_changed'],
      ['with self.assertWarns(DeprecationWarning): basket.pay()', 'with self.assertWarns(UserWarning): basket.pay()', 'expected_value_changed'],
      ['with self.assertLogs("shop", level="INFO"): basket.pay()', 'with self.assertLogs("shop", level="DEBUG"): basket.pay()', 'expected_value_changed'],
      ['self.assertEqual(basket.total, 5, "adds up")', 'self.assertEqual(basket.total, 6, "adds up")', 'expected_value_changed']
    ]
  end

  it 'names the side that changed for each assertion it knows' do
    given basket_tests(edits.map(&:first))
    change basket_tests(edits.map { |edit| edit[1] })
    expected = edits.each_with_index.map { |edit, place| ["BasketTests test_#{place}", edit.last] }

    assert_equal expected, flagged_in_order
  end

  def swaps
    [
      ['self.assertEqual(basket.total, 5)', 'self.assertTrue(basket.total)', 'assertion_removed'],
      ['self.assertEqual(basket.total, 5)', 'self.assertAlmostEqual(basket.total, 5)', 'assertion_changed'],
      ['self.assertEqual(basket.items, [2, 3])', 'self.assertCountEqual(basket.items, [2, 3])', 'assertion_changed'],
      ['self.assertIs(basket.paid, True)', 'self.assertTrue(basket.paid)', 'assertion_removed'],
      ['self.assertTrue(basket.paid)', 'self.assertFalse(basket.paid)', 'assertion_changed'],
      ['self.assertEqual(basket.total, 5)', 'assert basket.total != 5', 'assertion_changed'],
      ["with self.assertRaises(Declined):\n            basket.pay()", 'basket.pay()', 'assertion_removed'],
      ["basket.pay()\n        self.fail('should not get here')", 'basket.pay()', 'assertion_removed']
    ]
  end

  it 'is flagged as removed when an assertion is taken away or swapped for one given less, and as changed when swapped for one given as much' do
    given basket_tests(swaps.map(&:first))
    change basket_tests(swaps.map { |swap| swap[1] })

    assert_equal swaps.each_with_index.map { |swap, place| ["BasketTests test_#{place}", swap.last] },
      flagged_in_order.reject { |_, rule| rule == 'no_assertions' }
  end

  # unittest's older names, and the same check as pytest writes it.
  def rewrites
    [
      ['self.assertEquals(basket.total, 5)', 'self.assertEqual(basket.total, 5)'],
      ['self.assertNotEquals(basket.total, 5)', 'self.assertNotEqual(basket.total, 5)'],
      ['self.assert_(basket.paid)', 'self.assertTrue(basket.paid)'],
      ['self.failUnless(basket.paid)', 'self.assertTrue(basket.paid)'],
      ['self.failIf(basket.empty)', 'self.assertFalse(basket.empty)'],
      ['self.failUnlessEqual(basket.total, 5)', 'self.assertEqual(basket.total, 5)'],
      ['self.assertAlmostEquals(basket.total, 5.0)', 'self.assertAlmostEqual(basket.total, 5.0)'],
      ['self.assertRegexpMatches(basket.label, "items")', 'self.assertRegex(basket.label, "items")'],
      ['with self.assertRaisesRegexp(Declined, "funds"): basket.pay()', 'with self.assertRaisesRegex(Declined, "funds"): basket.pay()'],
      ['self.assertItemsEqual(basket.items, [2, 3])', 'self.assertCountEqual(basket.items, [2, 3])'],
      ['self.assertListEqual(basket.items, [2, 3])', 'self.assertEqual(basket.items, [2, 3])'],
      ['self.assertEqual(basket.total, 5)', 'assert basket.total == 5'],
      ['self.assertEqual(5, basket.total)', 'assert basket.total == 5'],
      ['self.assertNotEqual(basket.total, 5)', 'assert basket.total != 5'],
      ['self.assertTrue(basket.paid)', 'assert basket.paid'],
      ['self.assertFalse(basket.empty)', 'assert not basket.empty'],
      ['self.assertIsNone(basket.owner)', 'assert basket.owner is None'],
      ['self.assertIsNotNone(basket.owner)', 'assert basket.owner is not None'],
      ['self.assertIs(basket.owner, owner)', 'assert basket.owner is owner'],
      ['self.assertIn("apple", basket.names)', 'assert "apple" in basket.names'],
      ['self.assertNotIn("apple", basket.names)', 'assert "apple" not in basket.names'],
      ['self.assertIsInstance(basket.total, int)', 'assert isinstance(basket.total, int)'],
      ['self.assertNotIsInstance(basket.total, str)', 'assert not isinstance(basket.total, str)'],
      ['self.assertGreater(basket.total, 0)', 'assert basket.total > 0'],
      ['self.assertLessEqual(basket.total, 10)', 'assert basket.total <= 10'],
      ['self.assertTrue(basket.total == 5)', 'self.assertEqual(basket.total, 5)'],
      ['self.assertTrue(isinstance(basket.total, int))', 'self.assertIsInstance(basket.total, int)'],
      ['self.assertFalse("apple" in basket.names)', 'self.assertNotIn("apple", basket.names)'],
      ['self.assertEqual(basket.total, 5)', 'self.assertEqual(basket.total, 5, "adds up")'],
      ['self.assertEqual(basket.total, 5, "adds up")', 'self.assertEqual(basket.total, 5, msg="totals what is in it")'],
      ['self.assertTrue(basket.paid, "is paid")', 'self.assertTrue(basket.paid, "was paid")'],
      ['with self.assertRaises(Declined): basket.pay()', 'with pytest.raises(Declined): basket.pay()'],
      ['with self.assertRaisesRegex(Declined, "funds"): basket.pay()', 'with pytest.raises(Declined, match="funds"): basket.pay()'],
      ['self.assertRaises(Declined, basket.pay, 5)', "with self.assertRaises(Declined):\n            basket.pay(5)"],
      ['self.fail("not reached")', 'self.fail("never reached")'],
      ['self.fail("not reached")', 'pytest.fail("not reached")']
    ]
  end

  it 'is not flagged when an assertion is written another way that makes the same check' do
    given basket_tests(rewrites.map(&:first))
    change basket_tests(rewrites.map(&:last))

    assert_empty flagged
  end

  it 'is read the same in a class that inherits from a base test case of the project' do
    given('shop/tests.py' => "class BasketTests(ShopTestCase):\n    def test_total(self):\n        self.assertEqual(self.basket.total, 5)\n")
    change('shop/tests.py' => "class BasketTests(ShopTestCase):\n    def test_total(self):\n        self.assertEqual(self.basket.total, 6)\n")

    assert_equal [['BasketTests test_total', 'expected_value_changed']], flagged
  end
end

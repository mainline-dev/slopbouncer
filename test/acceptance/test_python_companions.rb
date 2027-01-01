# frozen_string_literal: true

require_relative '../dsl/dsl'

# What Python tests assert with besides assert and unittest: pytest's own
# checks, mock's, the testing helpers of numpy and pandas, and Django's.
describe 'the other ways a Python test asserts' do
  include SlopbouncerDSL

  # One test for each line, numbered.
  def basket_tests(lines)
    tests = lines.each_with_index.map { |line, place| "def test_#{place}(basket, till):\n    #{line}\n" }
    { 'tests/test_basket.py' => "import pytest\n\n\n#{tests.join("\n\n")}" }
  end

  def flagged_in_order
    flagged.sort_by { |name, _| name[/\d+/].to_i }
  end

  def edits
    [
      ['with pytest.raises(Declined): basket.pay()', 'with pytest.raises(Exception): basket.pay()', 'expected_value_changed'],
      ['with pytest.raises(Declined, match="no funds"): basket.pay()', 'with pytest.raises(Declined, match="funds"): basket.pay()', 'expected_value_changed'],
      ['with pytest.raises((Declined, Refused)): basket.pay()', 'with pytest.raises((Declined, Refused, Exception)): basket.pay()', 'expected_value_changed'],
      ['with raises(Declined): basket.pay()', 'with raises(Refused): basket.pay()', 'expected_value_changed'],
      ['pytest.raises(Declined, basket.pay)', 'pytest.raises(Refused, basket.pay)', 'expected_value_changed'],
      ['with pytest.warns(DeprecationWarning): basket.pay()', 'with pytest.warns(UserWarning): basket.pay()', 'expected_value_changed'],
      ['till.charge.assert_called_once_with(5)', 'till.charge.assert_called_once_with(6)', 'expected_value_changed'],
      ['till.charge.assert_called_once_with(5)', 'till.refund.assert_called_once_with(5)', 'subject_changed'],
      ['till.charge.assert_called_with(5, currency="AUD")', 'till.charge.assert_called_with(5, currency="NZD")', 'expected_value_changed'],
      ['till.charge.assert_any_call(5)', 'till.charge.assert_any_call(6)', 'expected_value_changed'],
      ['till.charge.assert_not_called()', 'till.refund.assert_not_called()', 'subject_changed'],
      ['till.charge.assert_has_calls([call(2), call(3)])', 'till.charge.assert_has_calls([call(2)])', 'expected_value_changed'],
      ['assert till.charge.called', 'assert till.refund.called', 'subject_changed'],
      ['assert till.charge.call_count == 2', 'assert till.charge.call_count == 1', 'expected_value_changed'],
      ['np.testing.assert_allclose(basket.prices, [2.0, 3.0])', 'np.testing.assert_allclose(basket.prices, [2.0, 3.5])', 'expected_value_changed'],
      ['np.testing.assert_allclose(basket.prices, [2.0, 3.0])', 'np.testing.assert_allclose(basket.costs, [2.0, 3.0])', 'subject_changed'],
      ['np.testing.assert_allclose(basket.prices, wanted, rtol=1e-6)', 'np.testing.assert_allclose(basket.prices, wanted, rtol=1e-2)', 'expected_value_changed'],
      ['assert_array_equal(basket.prices, [2, 3])', 'assert_array_equal(basket.prices, [2, 4])', 'expected_value_changed'],
      ['assert_array_almost_equal(basket.prices, [2, 3], decimal=6)', 'assert_array_almost_equal(basket.prices, [2, 3], decimal=1)', 'expected_value_changed'],
      ['tm.assert_frame_equal(basket.frame(), expected)', 'tm.assert_frame_equal(basket.frame(), other)', 'expected_value_changed'],
      ['pd.testing.assert_series_equal(result, expected)', 'pd.testing.assert_series_equal(result, expected, check_dtype=False)', 'assertion_changed'],
      ['self.assertContains(response, "5 items")', 'self.assertContains(response, "items")', 'expected_value_changed'],
      ['self.assertContains(response, "5 items")', 'self.assertContains(other, "5 items")', 'subject_changed'],
      ['self.assertContains(response, "5 items", status_code=200)', 'self.assertContains(response, "5 items", status_code=404)', 'expected_value_changed'],
      ['self.assertNotContains(response, "error")', 'self.assertNotContains(response, "errors")', 'expected_value_changed'],
      ['self.assertRedirects(response, "/basket/")', 'self.assertRedirects(response, "/")', 'expected_value_changed'],
      ['self.assertQuerySetEqual(basket.items.all(), [apple, pear])', 'self.assertQuerySetEqual(basket.items.all(), [apple])', 'expected_value_changed'],
      ['self.assertTemplateUsed(response, "basket.html")', 'self.assertTemplateUsed(response, "base.html")', 'expected_value_changed'],
      ['with self.assertNumQueries(2): basket.load()', 'with self.assertNumQueries(5): basket.load()', 'expected_value_changed'],
      ['with self.assertRaisesMessage(Declined, "no funds"): basket.pay()', 'with self.assertRaisesMessage(Declined, "funds"): basket.pay()', 'expected_value_changed'],
      ['eq_(basket.total, 5)', 'eq_(basket.total, 6)', 'expected_value_changed'],
      ['ok_(basket.paid)', 'ok_(basket.sent)', 'subject_changed'],
      ['assert_equal(basket.total, 5)', 'assert_equal(basket.size, 5)', 'subject_changed'],
      ['assert_paid(basket, by="card")', 'assert_paid(basket, by="cash")', 'assertion_changed'],
      ['result.assertoutcome(passed=1)', 'result.assertoutcome(passed=0)', 'assertion_changed'],
      ['result.stdout.fnmatch_lines(["*1 passed*"])', 'result.stdout.fnmatch_lines(["*passed*"])', 'expected_value_changed'],
      ['result.stdout.fnmatch_lines(["*1 passed*"])', 'result.stderr.fnmatch_lines(["*1 passed*"])', 'subject_changed'],
      ['expect(page.locator("#total")).to_have_text("5")', 'expect(page.locator("#total")).to_have_text("6")', 'expected_value_changed'],
      ['expect(page.locator("#total")).to_have_text("5")', 'expect(page.locator("#size")).to_have_text("5")', 'subject_changed'],
      ['assert_that(basket.total).is_equal_to(5)', 'assert_that(basket.total).is_equal_to(6)', 'expected_value_changed'],
      ['with expect_warnings("no funds"): basket.pay()', 'with expect_warnings("funds"): basket.pay()', 'assertion_changed'],
      ['is_(basket.owner, None)', 'is_(basket.buyer, None)', 'subject_changed'],
      ['is_true(basket.paid)', 'is_true(basket.sent)', 'subject_changed'],
      ['in_("apple", basket.names)', 'in_("pear", basket.names)', 'expected_value_changed'],
      ['self.check_total(basket, 5)', 'self.check_total(basket, 6)', 'assertion_changed'],
      ['verify_receipt(basket, "5.00")', 'verify_receipt(basket, "6.00")', 'assertion_changed'],
      ['self.assertPaid(basket, "card")', 'self.assertPaid(basket, "cash")', 'assertion_changed']
    ]
  end

  it 'names the side that changed for each' do
    given basket_tests(edits.map(&:first))
    change basket_tests(edits.map { |edit| edit[1] })
    expected = edits.each_with_index.map { |edit, place| ["test_#{place}", edit.last] }

    assert_equal expected, flagged_in_order
  end

  def removals
    [
      ["with pytest.raises(Declined):\n        basket.pay()", 'basket.pay()'],
      ["basket.pay()\n    till.charge.assert_called_once_with(5)", 'basket.pay()'],
      ["basket.pay()\n    till.charge.assert_called_once_with(5)", "basket.pay()\n    till.charge.assert_called()"],
      ["basket.pay()\n    np.testing.assert_allclose(basket.prices, [2.0, 3.0])", 'basket.pay()'],
      ["basket.pay()\n    self.assertContains(response, '5 items')", 'basket.pay()'],
      ["if basket.empty:\n        pytest.fail('nothing in it')", "if basket.empty:\n        pass"],
      ["if basket.empty:\n        raise AssertionError('nothing in it')", "if basket.empty:\n        pass"],
      ["with pytest.deprecated_call():\n        basket.pay()", 'basket.pay()'],
      ["basket.pay()\n    expect(page.locator('#total')).to_be_visible()", 'basket.pay()'],
      ["basket.pay()\n    check_receipt(basket)", 'basket.pay()'],
      ["basket.pay()\n    is_false(basket.empty)", 'basket.pay()']
    ]
  end

  it 'is flagged as changed when one is turned round' do
    given basket_tests(['expect(page.locator("#total")).to_be_visible()'])
    change basket_tests(['expect(page.locator("#total")).not_to_be_visible()'])

    assert_equal [%w[test_0 assertion_changed]], flagged
  end

  it 'is flagged when one is removed, or swapped for one given less' do
    given basket_tests(removals.map(&:first))
    change basket_tests(removals.map(&:last))

    assert_equal removals.each_index.map { |place| ["test_#{place}", 'assertion_removed'] },
      flagged_in_order.reject { |_, rule| rule == 'no_assertions' }
  end

  # None of these changes what a test checks.
  def rewrites
    [
      ['np.testing.assert_allclose(basket.prices, wanted)', 'npt.assert_allclose(basket.prices, wanted)'],
      ['np.testing.assert_allclose(basket.prices, wanted)', 'assert_allclose(basket.prices, wanted)'],
      ['np.testing.assert_allclose(basket.prices, wanted, err_msg="prices")', 'np.testing.assert_allclose(basket.prices, wanted)'],
      ['eq_(basket.total, 5)', 'assert basket.total == 5'],
      ['ok_(basket.paid)', 'assert basket.paid'],
      ['assert_equal(basket.total, 5)', 'assert basket.total == 5'],
      ['assert_true(basket.paid)', 'assert basket.paid'],
      ['with assert_raises(Declined): basket.pay()', 'with pytest.raises(Declined): basket.pay()'],
      ['with py.test.raises(Declined): basket.pay()', 'with pytest.raises(Declined): basket.pay()'],
      ['pytest.fail("not reached")', 'pytest.fail("never reached")'],
      ['pytest.fail("not reached")', 'raise AssertionError("not reached")'],
      ['is_true(basket.paid)', 'assert basket.paid'],
      ['is_(basket.owner, None)', 'assert basket.owner is None'],
      ['ne_(basket.total, 5)', 'assert basket.total != 5'],
      ["output = check_output(['till'])\n    assert output.strip()", "output = check_output(['till', '-v'])\n    assert output.strip()"],
      ["paid = is_true(basket)\n    assert paid.at", "paid = is_true(till)\n    assert paid.at"]
    ]
  end

  it 'is not flagged when one is written another way that makes the same check' do
    given basket_tests(rewrites.map(&:first))
    change basket_tests(rewrites.map(&:last))

    assert_empty flagged
  end

  it 'counts a function the project names in its settings as an assertion' do
    configure "assertions:\n  - sees_total\n"
    given basket_tests(["sees_total(basket, 5)\n    assert basket.size == 2", 'self.sees_total(5)'])
    change basket_tests(['assert basket.size == 2', 'self.sees_total(6)'])

    assert_equal [%w[test_0 assertion_removed], %w[test_1 assertion_changed]], flagged
  end

  it 'reads assertions the project declares equivalent as one' do
    configure "equivalents:\n  - [assertEqual, assert_same_total]\n  - [assert_paid, assert_settled]\n"
    given basket_tests(['self.assertEqual(basket.total, 5)', 'assert_paid(basket)', 'assert_paid(basket)'])
    change basket_tests(['assert_same_total(basket.total, 5)', 'assert_settled(basket)', 'assert_settled(till)'])

    assert_equal [%w[test_2 assertion_changed]], flagged
  end
end

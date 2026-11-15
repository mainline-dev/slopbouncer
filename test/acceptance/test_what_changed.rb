# frozen_string_literal: true

require_relative '../dsl/dsl'

# An assertion has two sides: what it expects, and the thing it checks.
# Slopbouncer says which side an edit changed, and says so plainly when it
# does not know the assertion well enough to tell.
describe 'an edited assertion' do
  include SlopbouncerDSL

  def order_test(*lines)
    "describe 'Order' do\n  it 'is paid' do\n#{lines.map { |line| "    #{line}\n" }.join}  end\nend\n"
  end

  def edited
    findings.map { |finding| finding.values_at('rule', 'before', 'after') }
  end

  it 'is said to check something else when the thing it checks changes' do
    given order_test("assert_equal 'paid', order.status")
    change order_test("assert_equal 'paid', order.state")

    assert_equal [['subject_changed', 'order.status', 'order.state']], edited
  end

  it 'is said to check something else when the one thing it checks changes' do
    given order_test('refute_nil order.paid_at')
    change order_test('refute_nil order.created_at')

    assert_equal [['subject_changed', 'order.paid_at', 'order.created_at']], edited
  end

  # Each assertion the reader knows, with one argument edited, and what the
  # edit is called. An argument past the end of what it knows, such as the
  # message an assertion shows when it fails, is on no side it can name.
  def edits
    [
      ['assert_same :paid, order.status', 'assert_same :paid, order.state', 'subject_changed'],
      ['assert_same :paid, order.status', 'assert_same :due, order.status', 'expected_value_changed'],
      ['assert_in_delta 9.99, order.total, 0.01', 'assert_in_delta 9.99, order.subtotal, 0.01', 'subject_changed'],
      ['assert_in_delta 9.99, order.total, 0.01', 'assert_in_delta 8.99, order.total, 0.01', 'expected_value_changed'],
      ['assert_in_delta 9.99, order.total, 0.01', 'assert_in_delta 9.99, order.total, 0.5', 'expected_value_changed'],
      ['refute_match(/unpaid/, order.note)', 'refute_match(/unpaid/, order.memo)', 'subject_changed'],
      ['refute_match(/unpaid/, order.note)', 'refute_match(/due/, order.note)', 'expected_value_changed'],
      ['assert_instance_of Money, order.total', 'assert_instance_of Money, order.subtotal', 'subject_changed'],
      ['assert_instance_of Money, order.total', 'assert_instance_of Integer, order.total', 'expected_value_changed'],
      ['assert_kind_of Numeric, order.total', 'assert_kind_of Numeric, order.subtotal', 'subject_changed'],
      ['assert_kind_of Numeric, order.total', 'assert_kind_of Money, order.total', 'expected_value_changed'],
      ['assert_includes order.states, :paid', 'assert_includes order.flags, :paid', 'subject_changed'],
      ['assert_includes order.states, :paid', 'assert_includes order.states, :due', 'expected_value_changed'],
      ['refute_predicate order, :refunded?', 'refute_predicate order.invoice, :refunded?', 'subject_changed'],
      ['refute_predicate order, :refunded?', 'refute_predicate order, :void?', 'expected_value_changed'],
      ['assert_respond_to order, :pay', 'assert_respond_to order.invoice, :pay', 'subject_changed'],
      ['assert_respond_to order, :pay', 'assert_respond_to order, :refund', 'expected_value_changed'],
      ['assert_operator order.total, :>, 0', 'assert_operator order.subtotal, :>, 0', 'subject_changed'],
      ['assert_operator order.total, :>, 0', 'assert_operator order.total, :>=, 0', 'expected_value_changed'],
      ['assert_empty order.errors', 'assert_empty order.warnings', 'subject_changed'],
      ['assert order.paid?', 'assert order.settled?', 'subject_changed'],
      ['_(order.status).must_equal :paid', '_(order.status).must_equal :due', 'expected_value_changed'],
      ['assert_raises(Declined) { order.pay }', 'assert_raises(Refused) { order.pay }', 'expected_value_changed'],
      ["assert_equal :paid, order.status, 'is paid'", "assert_equal :paid, order.status, 'is settled'", 'assertion_changed']
    ]
  end

  # One test for each line, numbered.
  def order_tests(lines)
    tests = lines.each_with_index.map { |line, place| "  it 'checks #{place}' do\n    #{line}\n  end\n" }
    "describe 'Order' do\n#{tests.join}end\n"
  end

  it 'names the side that changed for each assertion it knows' do
    given order_tests(edits.map(&:first))
    change order_tests(edits.map { |edit| edit[1] })
    expected = edits.each_with_index.map { |edit, place| ["Order checks #{place}", edit.last] }

    assert_equal expected, flagged.sort_by { |name, _| name[/\d+/].to_i }
  end

  it 'is said to have changed, without naming a side, when it is a helper the project named' do
    configure "assertions:\n  - sees_status\n"
    given order_test("sees_status 'paid'")
    change order_test("sees_status 'due'")

    assert_equal [['assertion_changed', "'paid'", "'due'"]], edited
  end
end

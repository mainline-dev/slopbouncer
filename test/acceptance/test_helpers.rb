# frozen_string_literal: true

require_relative '../dsl/dsl'

# A test can assert through a helper of its own, as in assert paid?(order).
# When the helper changes, every test that asserts through it checks
# something different, though none of them changed. Slopbouncer cannot judge
# such a change, so it says what changed and how far it reaches.
describe 'a helper that tests assert through' do
  include SlopbouncerDSL

  def checks(body)
    { 'test/support/order_checks.rb' => "module OrderChecks\n  def paid?(order)\n    #{body}\n  end\nend\n" }
  end

  def order_tests
    tests = %w[card cash voucher].map { |way| "  it 'is paid by #{way}' do\n    assert paid?(order)\n  end\n" }
    { 'test/test_order.rb' => "describe 'Order' do\n#{tests.join}end\n" }
  end

  it 'is flagged once when it changes, saying how many tests assert through it' do
    given checks("order.status == 'paid'").merge(order_tests)
    change checks('true')

    assert_equal [['paid?', 'helper_changed']], flagged
    assert_includes findings.first['detail'], '3 tests'
    assert_equal 'test/support/order_checks.rb', findings.first['file']
  end

  it 'is not flagged when it changes and no assertion calls it' do
    given('test/support/orders.rb' => "module Orders\n  def an_order\n    Order.new(total: 5)\n  end\nend\n",
      'test/test_order.rb' => "describe 'Order' do\n  it 'adds up' do\n    order = an_order\n    assert_equal 5, order.total\n  end\nend\n")
    change('test/support/orders.rb' => "module Orders\n  def an_order\n    Order.new(total: 6)\n  end\nend\n")

    assert_empty flagged
  end

  it 'is not flagged when it is only reformatted' do
    given checks("order.status == 'paid'").merge(order_tests)
    change checks('(order.status == "paid")'.delete('()'))

    assert_empty flagged
  end
end

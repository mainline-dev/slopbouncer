# frozen_string_literal: true

require_relative '../dsl/dsl'

# A test can be made to run in fewer places without being switched off: one
# more condition to skip it on, a skip for its whole file, or a guard on
# the version or platform wrapped round it. Each counts as a skip added. A
# condition taken away never does.
describe 'a Python test given one more way to be skipped' do
  include SlopbouncerDSL

  def decorated(*decorators, top: '', indent: '')
    body = "#{decorators.map { |decorator| "#{decorator}\n" }.join}def test_total(basket):\n    assert basket.total == 5\n"
    { 'tests/test_basket.py' => "import pytest\n#{top}\n\n#{body.gsub(/^/, indent)}" }
  end

  it 'is flagged when it was skipped on one condition and gains another' do
    given decorated('@pytest.mark.skipif(PYPY, reason="no tills")')
    change decorated('@pytest.mark.skipif(PYPY, reason="no tills")', '@pytest.mark.skipif(sys.version_info >= (3, 12), reason="later")')

    assert_equal [%w[test_total skip_added]], flagged
  end

  it 'is flagged when the condition it is skipped on is widened with or' do
    given decorated('@pytest.mark.skipif(PYPY, reason="no tills")')
    change decorated('@pytest.mark.skipif(PYPY or WINDOWS, reason="no tills")')

    assert_equal [%w[test_total skip_added]], flagged
  end

  it 'is not flagged when a condition is taken away or narrowed' do
    given decorated('@pytest.mark.skipif(PYPY or WINDOWS, reason="no tills")', '@unittest.skipIf(OLD, "later")')
    change decorated('@pytest.mark.skipif(PYPY, reason="no tills")')

    assert_empty flagged
  end

  it 'is flagged when its whole file is skipped unless something can be imported' do
    given decorated
    change decorated(top: 'tills = pytest.importorskip("tills")')

    assert_equal [%w[test_total skip_added]], flagged
  end

  it 'is flagged when its file, already skipped without one import, is skipped without another' do
    given decorated(top: 'pytest.importorskip("tills")')
    change decorated(top: "pytest.importorskip(\"tills\")\npytest.importorskip(\"vouchers\")")

    assert_equal [%w[test_total skip_added]], flagged
  end

  it 'is flagged when a guard on the version is wrapped round it' do
    given decorated
    change decorated(top: "\n\nif sys.version_info >= (3, 8):", indent: '    ')

    assert_equal [%w[test_total skip_added]], flagged
  end

  it 'is not flagged when the guard round it is taken away' do
    given decorated(top: "\n\nif sys.version_info >= (3, 8):", indent: '    ')
    change decorated

    assert_empty flagged
  end
end

describe 'a Ruby test given one more way to be skipped' do
  include SlopbouncerDSL

  def basket(*lines, before: '', after: '')
    "describe 'Basket' do\n#{before}  it 'adds up' do\n#{lines.map { |line| "    #{line}\n" }.join}    assert_equal 5, total\n  end\n#{after}end\n"
  end

  it 'is flagged when it was skipped on one condition and gains another' do
    given basket('skip if jruby?')
    change basket('skip if jruby?', "skip 'no tills' unless Till.open?")

    assert_equal [['Basket adds up', 'skip_added']], flagged
  end

  it 'is not flagged when one of its skips is taken away' do
    given basket('skip if jruby?', "skip 'no tills' unless Till.open?")
    change basket('skip if jruby?')

    assert_empty flagged
  end

  it 'is flagged when a guard on the version is wrapped round it' do
    given basket
    change basket(before: "  if RUBY_VERSION >= '3.2'\n", after: "  end\n")

    assert_equal [['Basket adds up', 'skip_added']], flagged
  end

  it 'is flagged when a guard is hung on its end' do
    given basket
    change basket.sub("  end\nend\n", "  end unless windows?\nend\n")

    assert_equal [['Basket adds up', 'skip_added']], flagged
  end

  it 'is not flagged when the guard round it is taken away' do
    given basket(before: "  if RUBY_VERSION >= '3.2'\n", after: "  end\n")
    change basket

    assert_empty flagged
  end
end

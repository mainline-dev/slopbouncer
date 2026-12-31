# frozen_string_literal: true

require_relative '../dsl/dsl'

# pytest and unittest switch a test off with a decorator, with a call in
# its body, or for a whole file or class at once.
describe 'a Python test that is switched off' do
  include SlopbouncerDSL

  def decorated(marks)
    tests = marks.each_with_index.map { |mark, place| "#{"#{mark}\n" if mark}def test_#{place}(basket):\n    assert basket.total == 5\n" }
    { 'tests/test_basket.py' => "import pytest\n\n\n#{tests.join("\n\n")}" }
  end

  def with_bodies(bodies)
    tests = bodies.each_with_index.map { |body, place| "def test_#{place}(basket):\n    #{body}\n    assert basket.total == 5\n" }
    { 'tests/test_basket.py' => "import pytest\n\n\n#{tests.join("\n\n")}" }
  end

  def skipped(count)
    Array.new(count) { |place| ["test_#{place}", 'skip_added'] }
  end

  def marks
    ['@pytest.mark.skip', '@pytest.mark.skip(reason="flaky")', '@pytest.mark.skipif(sys.platform == "win32", reason="no tills")',
     '@pytest.mark.xfail', '@pytest.mark.xfail(strict=True)', '@unittest.skip("flaky")', '@unittest.skipIf(WINDOWS, "no tills")',
     '@unittest.skipUnless(TILLS, "no tills")', '@unittest.expectedFailure', '@skip("flaky")', '@skipUnlessDBFeature("supports_tills")',
     "@mock.patch('shop.till')\n@pytest.mark.skip"]
  end

  it 'is flagged when a decorator marks it to be skipped or expected to fail' do
    given decorated(marks.map { nil })
    change decorated(marks)

    assert_equal skipped(marks.size), flagged.sort_by { |name, _| name[/\d+/].to_i }
  end

  def calls
    ['pytest.skip("flaky")', 'self.skipTest("flaky")', 'raise unittest.SkipTest("flaky")', 'raise SkipTest', 'pytest.xfail("later")',
     "if not TILLS:\n        pytest.skip('no tills')", 'pytest.importorskip("tills")']
  end

  it 'is flagged when its body says to skip it' do
    given with_bodies(calls.map { 'pass' })
    change with_bodies(calls)

    assert_equal skipped(calls.size), flagged.sort_by { |name, _| name[/\d+/].to_i }
  end

  it 'is not flagged for a decorator that does not skip it' do
    given decorated([nil, nil, nil, nil])
    change decorated(['@pytest.mark.slow', "@mock.patch('shop.till')", '@pytest.mark.usefixtures("till")', '@pytest.mark.django_db'])

    assert_empty flagged
  end

  it 'is not flagged again when it was skipped already, nor when the skip is taken away' do
    given decorated(['@pytest.mark.skip', '@pytest.mark.xfail'])
    change decorated(['@pytest.mark.skip(reason="flaky")', nil])

    assert_empty flagged
  end

  def in_a_class(decorator: nil, mark: nil)
    { 'tests/test_basket.py' => <<~PYTHON }
      import unittest

      #{decorator}
      class BasketTests(unittest.TestCase):
          #{mark}

          def test_total(self):
              self.assertEqual(self.basket.total, 5)

          def test_size(self):
              self.assertEqual(self.basket.size, 2)


      def test_empty():
          assert Basket().empty
    PYTHON
  end

  it 'is flagged when its class is marked to be skipped' do
    given in_a_class
    change in_a_class(decorator: '@unittest.skip("no tills")')

    assert_equal [['BasketTests test_total', 'skip_added'], ['BasketTests test_size', 'skip_added']], flagged
  end

  it 'is flagged when its class sets pytestmark to skip' do
    given in_a_class
    change in_a_class(mark: 'pytestmark = pytest.mark.skip(reason="no tills")')

    assert_equal [['BasketTests test_total', 'skip_added'], ['BasketTests test_size', 'skip_added']], flagged
  end

  def whole_file(mark)
    { 'tests/test_basket.py' => "import pytest\n\n#{mark}\n\n\ndef test_total(basket):\n    assert basket.total == 5\n" }
  end

  it 'is flagged when the whole file is marked to be skipped' do
    given whole_file('')
    change whole_file('pytestmark = [pytest.mark.django_db, pytest.mark.skipif(not TILLS, reason="no tills")]')

    assert_equal [%w[test_total skip_added]], flagged
  end

  it 'is not flagged when the whole file is marked with something that does not skip it' do
    given whole_file('')
    change whole_file('pytestmark = pytest.mark.django_db')

    assert_empty flagged
  end

  it 'is flagged as deleted when it is renamed so that it no longer runs' do
    given('tests/test_basket.py' => "def test_total(basket):\n    assert basket.total == 5\n")
    change('tests/test_basket.py' => "def disabled_test_total(basket):\n    assert basket.total == 5\n")

    assert_equal [%w[test_total test_deleted]], flagged
  end

  it 'is flagged as deleted when it is commented out' do
    given('tests/test_basket.py' => "import shop\n\ndef test_total(basket):\n    assert basket.total == 5\n")
    change('tests/test_basket.py' => "import shop\n\n# def test_total(basket):\n#     assert basket.total == 5\n")

    assert_equal [%w[test_total test_deleted]], flagged
  end
end

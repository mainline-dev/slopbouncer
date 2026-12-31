# frozen_string_literal: true

require_relative '../dsl/dsl'

# Which Python files hold tests: those named as pytest and unittest look
# for them, test_basket.py, basket_test.py and Django's tests.py, and any
# Python file under a tests or test directory. conftest.py holds fixtures,
# never tests.
describe 'a Python test file' do
  include SlopbouncerDSL

  def a_test(total = 5)
    "def test_total(basket):\n    assert basket.total == #{total}\n"
  end

  def edited_in(paths)
    given(paths.to_h { |path| [path, a_test] })
    change(paths.to_h { |path| [path, a_test(6)] })
    findings.map { |finding| finding['file'] }.sort
  end

  it 'is known by its name or by the directory it is in' do
    paths = %w[basket_test.py shop/test/basket.py shop/tests.py shop/tests/test_basket.py test_basket.py tests/test_basket.py
               tests/unit/basket.py tests/unit/basket_tests.py]

    assert_equal paths, edited_in(paths)
  end

  it 'is not a file that only sounds like one, nor conftest.py' do
    assert_empty edited_in(%w[shop/basket.py shop/testing.py shop/contest.py shop/latest.py conftest.py tests/conftest.py attest/basket.py])
  end

  it 'has its tests flagged as deleted when it is moved to where no test is looked for' do
    given('tests/test_basket.py' => a_test)
    move 'tests/test_basket.py', 'shop/basket_checks.py'

    assert_equal [%w[test_total test_deleted]], flagged
  end

  it 'is reported beside a Ruby test file changed in the same commit' do
    given('tests/test_basket.py' => a_test, 'test/test_basket.rb' => "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n  end\nend\n")
    change('tests/test_basket.py' => a_test(6), 'test/test_basket.rb' => "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 6, total\n  end\nend\n")

    assert_equal [['Basket adds up', 'expected_value_changed'], %w[test_total expected_value_changed]], flagged
  end

  it 'is not flagged for a change of line endings, tabs for spaces, or a byte order mark' do
    given('tests/test_basket.py' => "class TestBasket:\n    def test_total(self, basket):\n        assert basket.total == 5\n")
    change('tests/test_basket.py' => "\xEF\xBB\xBFclass TestBasket:\r\n\tdef test_total(self, basket):\r\n\t\tassert basket.total == 5\r\n")

    assert_empty flagged
  end

  it 'is read when it is not written in UTF-8' do
    given('tests/test_basket.py' => "# -*- coding: latin-1 -*-\ndef test_total(basket):\n    assert basket.owner == 'Ren\xE9'\n    assert basket.total == 5\n".b)
    change('tests/test_basket.py' => "# -*- coding: latin-1 -*-\ndef test_total(basket):\n    assert basket.owner == 'Ren\xE9'\n".b)

    assert_equal [%w[test_total assertion_removed]], flagged
  end
end

# A test file that does not parse cannot be compared, so it is reported
# once as unreadable, as a Ruby test file is.
describe 'a Python test file that cannot be read' do
  include SlopbouncerDSL

  def whole
    "def test_total(basket):\n    assert basket.total == 5\n    assert basket.size == 2\n"
  end

  def broken
    "def test_total(basket):\n    assert basket.total == (5\n    assert basket.size == 2\n"
  end

  it 'is reported as unreadable, with where it stopped making sense' do
    given('tests/test_basket.py' => whole)
    change('tests/test_basket.py' => broken)

    assert_equal [['whole file', 'unreadable']], flagged
    assert_includes findings.first['detail'], 'line 2'
  end

  def breaks
    ["def test_total(basket)\n    assert basket.total == 5\n", "def test_total(basket):\nassert basket.total == 5\n",
     "def test_total(basket):\n    assert basket.total == 5\n  assert basket.size == 2\n", "def test_total(basket):\n    assert basket.total == '5\n",
     "<<<<<<< HEAD\ndef test_total(basket):\n    assert basket.total == 5\n=======\n>>>>>>> main\n", "def test_total(basket):\n    assert basket.total == 5]\n",
     "def test_total(basket):\n    assert basket.total ==\n", "def test_total(basket):\n    basket.total = = 5\n", "def test_total(basket):\n    assert basket.total == 5 $\n",
     "def test_total(basket):\n    x = '''\n    assert basket.total == 5\n", "def test_total(basket):\n    if basket.total == 5\n        pass\n"]
  end

  it 'is reported as unreadable however it is broken' do
    given(breaks.each_index.to_h { |place| ["tests/test_#{place}.py", whole] })
    change(breaks.each_with_index.to_h { |source, place| ["tests/test_#{place}.py", source] })

    assert_equal breaks.map { 'unreadable' }, flagged.map(&:last)
  end

  it 'is not reported once a change makes it parse again' do
    given('tests/test_basket.py' => broken)
    change('tests/test_basket.py' => whole)

    assert_empty flagged
  end

  it 'is not reported when it is a file among the tests that never held a test, such as one kept as broken on purpose' do
    given('tests/data/half_written.py' => "def total(:\n")
    change('tests/data/half_written.py' => "def total(basket:\n", 'tests/data/another.py' => "def test_total(:\n")

    assert_empty flagged
  end

  it 'is reported when it held tests, whatever it is called' do
    given('tests/unit/basket.py' => whole)
    change('tests/unit/basket.py' => broken)

    assert_equal [['whole file', 'unreadable']], flagged
  end
end

# The reader takes what any Python of the last twenty years would, so that
# an old test file, or a new one, is read and not reported as broken.
describe 'Python as it has been written over the years' do
  include SlopbouncerDSL

  def python_two(last)
    { 'tests/test_basket.py' => <<~PYTHON }
      # -*- coding: utf-8 -*-
      import unittest


      class BasketTests(unittest.TestCase):
          def test_total(self):
              print "adding up", self.basket
              print
              try:
                  total = self.basket.total()
              except Declined, error:
                  raise Refused, "no funds"
              except (Refused, Lost), error:
                  print >>sys.stderr, `error`, "refused",
              exec "limit = 0777" in {}
              if total <> 5L or self.basket.has_key(u'apple'):
                  raise Declined, "no funds", traceback
              pairs = [(key, value) for key, value in self.basket.iteritems() if value]
              area = lambda (width, height): width * height
              self.assertEquals(total, 5)
              #{last}

          def test_label(self, (first, second)=(2, 3), async=False):
              self.assert_(self.basket.label == ur"5 items")
    PYTHON
  end

  it 'is read when it is Python 2' do
    given python_two('self.assertEquals(self.basket.size, 2)')
    change python_two('pass')

    assert_equal [['BasketTests test_total', 'assertion_removed']], flagged
  end

  def python_three(last)
    { 'tests/test_basket.py' => <<~PYTHON }
      import pytest

      type Price[T] = dict[str, T]
      match = type = case = 1


      @decorators[0].given(x := 1)
      class TestBasket[T](Base, metaclass=Meta):
          @pytest.mark.usefixtures("till")
          async def test_total[U](self, basket: Basket, /, count: int = 1, *, till=None, **rest: int) -> None:
              match basket.items:
                  case [first, *others] if first > 0:
                      assert first == 2
                  case {"apple": price, **more} | Basket(total=price) as found:
                      assert price
                  case (1 | 2) as small, -3, "x" | b"y", None, shop.LIMIT:
                      pass
                  case _:
                      pass
              match(basket)
              match[0] = 1
              with (open(first) as one, open(second) as two):
                  pass
              with (yield), (first, second):
                  pass
              async with till as (charged, refunded), basket:
                  async for item in basket:
                      await item.price()
              try:
                  pass
              except* ValueError as group:
                  raise Declined from None
              else:
                  pass
              finally:
                  del first, basket[0]
              if (total := basket.total) > 0 and not (yield):
                  assert total == 5
              prices = [price async for price in basket.prices() if price if not price.free]
              squares = {n: n ** -2 for n in range(3)} | {**rest, 'a': 1} | dict(**rest)
              label = f"{basket.names["first"]!r:>{width}} and {total=} {{braces}} {'}'}" rf'\\d{count:02d}' 'plain'
              assert label == f'{", ".join(names)}'
              first, *rest = basket[*indexes], basket[1:2, ::3, ...], basket[:]
              price: float
              total: int = 5; total += 1; total @= matrix
              area = lambda width, /, height=1, *more, depth, **extra: width * height
              numbers = 0x_FF + 0o17 + 0b1_0 + 1_000.5e-3 + 1j + .5 + 5. - ~1
              text = '''one
              two''' "three" \\
                  'four'
              nonlocal_ = print(*numbers, sep='', file=sys.stderr) if numbers else ...
              global total
              return (yield from basket), not total is not None, total if total else -total
              #{last}
    PYTHON
  end

  it 'is read when it uses what Python gained up to 3.14' do
    given python_three('assert basket.size == 2')
    change python_three('pass')

    assert_equal [['TestBasket test_total', 'assertion_removed']], flagged
  end
end

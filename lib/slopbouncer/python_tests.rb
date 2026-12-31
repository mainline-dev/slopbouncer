# frozen_string_literal: true

require_relative 'python_syntax'

module Slopbouncer
  # Reads a Python test file into a table of its tests, as RubyTests does for
  # Ruby: each test's full name, the assertions it makes, whether it is
  # marked to be skipped, and its body. A test is a function or method whose
  # name starts with test, as pytest and unittest both find them.
  module PythonTests
    Test = Struct.new(:name, :assertions, :skipped, :body, :hooked, :form, keyword_init: true)
    Assertion = Struct.new(:method, :arguments, :source, :forms, :form, :sides, :names, keyword_init: true)

    # helpers: the project's own function names that count as assertions.
    def self.in(source, helpers: [])
      Reader.new(PythonSyntax.parse(source), helpers).read
    rescue PythonSyntax::Error
      []
    end

    # Where a file stops parsing, as "line 3: invalid syntax", or nil when
    # it parses.
    def self.unreadable(source)
      PythonSyntax.parse(source)
      nil
    rescue PythonSyntax::Error => e
      e.message
    end

    # Walks the syntax tree, keeping the names of the classes it is inside.
    class Reader
      Node = PythonSyntax::Node

      # A comparison and the one that is true exactly when it is not.
      OPPOSITES = { '==' => '!=', '!=' => '==', 'in' => 'not in', 'not in' => 'in', 'is' => 'is not', 'is not' => 'is' }.freeze
      IDENTITY = { '==' => 'is', '!=' => 'is not' }.freeze
      MEMBERSHIP = ['in', 'not in'].freeze
      SYMMETRIC = ['==', '!=', 'is', 'is not'].freeze
      # Built-in questions about a value: what is asked about, then what is
      # expected of it.
      ABOUT = %w[isinstance issubclass hasattr].freeze
      # Questions a value answers about itself, with what is expected as
      # their arguments.
      QUESTIONS = %w[startswith endswith issubset issuperset isdisjoint has_key].freeze

      def initialize(tree, helpers)
        @tree = tree
        @helpers = helpers.map(&:to_s)
        @tests = []
        @groups = []
      end

      def read
        visit(@tree.root.parts[0])
        @tests
      end

      private

      # Tests are looked for at the top of the file and in classes, and in
      # the blocks round them, such as if sys.platform == 'linux':.
      def visit(statements)
        statements.each do |statement|
          case statement.type
          when :def then test(statement) if statement.parts[0].start_with?('test')
          when :class then inside(statement.parts[0]) { visit(statement.parts[2]) }
          when :if, :while then visit(statement.parts[1]) && visit(statement.parts[2])
          when :for then visit(statement.parts[2]) && visit(statement.parts[3])
          when :with then visit(statement.parts[1])
          when :try then tried(statement)
          end
        end
      end

      def tried(statement)
        body, handlers, otherwise, final = statement.parts
        [body, *handlers.map { |handler| handler.parts[2] }, otherwise, final].each { |block| visit(block) }
      end

      def inside(name)
        @groups.push(name)
        yield
      ensure
        @groups.pop
      end

      def test(node)
        name, _takes, body = node.parts
        body = body.drop(1) if docstring?(body.first)
        @tests << Test.new(
          name:       [*@groups, name].join(' '),
          assertions: asserting_in(body).flat_map { |found| assertion(found) },
          skipped:    false,
          body:       body.empty? ? [] : @tree.lines(body.first.first, node.last),
          hooked:     false,
          form:       PythonSyntax.form(body)
        )
      end

      # A string on its own at the top of a test describes it, as a comment does.
      def docstring?(statement)
        statement&.type == :expr && statement.parts[0].type == :str
      end

      # Every node in some code, outermost first, in the order written.
      def each_node(part, &block)
        case part
        when Node
          yield part
          part.parts.each { |inner| each_node(inner, &block) }
        when Array then part.each { |inner| each_node(inner, &block) }
        end
      end

      # The nodes in a test's body that assert something.
      def asserting_in(body)
        found = []
        each_node(body) { |node| found << node if node.type == :assert }
        found
      end

      # An assert statement. The message it shows when it fails is not part
      # of what it checks. assert paid and sent makes two checks.
      def assertion(node)
        truths(node, node.parts[0])
      end

      def truths(node, expression)
        return truth(node, expression) unless expression.type == :and

        expression.parts.flat_map { |part| truths(part, part) }
      end

      # Something asserted to be true, or not, read for what it compares.
      # not total == 5 is total != 5, and so on, so each check has one name
      # however it was written.
      def truth(node, expression, negated = false)
        case expression.type
        when :not then truth(node, expression.parts[0], !negated)
        when :compare then compared(node, expression, negated)
        when :call then asked(node, expression, negated)
        else made(node, negated ? 'assert not' : 'assert', [expression], %i[subject])
        end
      end

      def compared(node, expression, negated)
        left, operators, rights = expression.parts
        return chained(node, expression, negated) unless operators.size == 1

        operator = operators.first
        operator, negated = OPPOSITES.fetch(operator), false if negated && OPPOSITES.key?(operator)
        comparing(node, operator, left, rights.first, negated)
      end

      # One thing compared with another. Comparing with None by == is read
      # as is None. Which side is expected is told from the values: the one
      # written out as a constant, or else the one on the right, and for in,
      # the one looked for.
      def comparing(node, operator, left, right, negated = false)
        operator = IDENTITY.fetch(operator, operator) if [left, right].any? { |side| none?(side) }
        fixed = fixed?(left) && !fixed?(right)
        sides = if MEMBERSHIP.include?(operator) then fixed?(right) && !fixed?(left) ? %i[subject expected] : %i[expected subject]
                else fixed ? %i[expected subject] : %i[subject expected]
                end
        made(node, "assert#{' not' if negated} #{operator}", [left, right], sides, either_way: SYMMETRIC.include?(operator))
      end

      def chained(node, expression, negated)
        left, operators, rights = expression.parts
        values = [left, *rights]
        # What a chain holds in its middle is checked against its two ends.
        sides = values.each_with_index.map { |value, place| fixed?(value) || place.zero? || place == values.size - 1 ? :expected : :subject }
        made(node, "assert#{' not' if negated} #{operators.join(' ')}", values, sides)
      end

      # A call asserted to be true. isinstance(total, int) and its like are
      # known: what is checked, then what is expected of it. So are a
      # string's own questions, such as name.startswith('gift').
      def asked(node, expression, negated)
        function, arguments = expression.parts
        prefix = "assert#{' not' if negated}"
        plain = arguments.none? { |argument| %i[keyword star double_star].include?(argument.type) }
        if plain && function.type == :name && ABOUT.include?(function.parts[0]) && arguments.size == 2
          made(node, "#{prefix} #{function.parts[0]}", arguments, %i[subject expected])
        elsif plain && function.type == :attr && QUESTIONS.include?(function.parts[1]) && arguments.any?
          made(node, "#{prefix} .#{function.parts[1]}", [function.parts[0], *arguments], [:subject, *arguments.map { :expected }])
        else made(node, prefix, [expression], %i[subject])
        end
      end

      def none?(node)
        node.type == :const && node.parts[0] == :None
      end

      # Whether a value is written out in the test: a number, a string,
      # None, a list of them, a NAME_IN_CAPITALS, or something built from
      # only those, such as Decimal('1.50') or pytest.approx(0.3).
      def fixed?(node)
        case node.type
        when :num, :const, :ellipsis then true
        when :str then node.form.first != :filled
        when :name then node.parts[0].match?(/\A[A-Z][A-Z0-9_]*\z/)
        when :unary then fixed?(node.parts[1])
        when :binary then fixed?(node.parts[1]) && fixed?(node.parts[2])
        when :tuple, :list, :set then node.parts[0].all? { |item| fixed?(item) }
        when :dict then node.parts[0].all? { |key, value| (key.nil? || fixed?(key)) && fixed?(value) }
        when :keyword then fixed?(node.parts[1])
        when :call then node.parts[1].any? && node.parts[1].all? { |argument| fixed?(argument) }
        else false
        end
      end

      # either_way: the check is the same with its two sides swapped, as
      # total == 5 is 5 == total.
      def made(node, method, parts, sides, either_way: false)
        forms = parts.map(&:form)
        Assertion.new(method: method, arguments: parts.map { |part| @tree.text(part) }, source: @tree.text(node),
          forms: forms, form: [method, *(either_way ? forms.sort_by(&:hash) : forms)], sides: sides, names: [])
      end
    end
  end
end

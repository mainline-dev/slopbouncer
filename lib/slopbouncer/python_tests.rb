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
          assertions: asserting_in(body).map { |found| assertion(found) },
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
      # of what it checks.
      def assertion(node)
        truth(node, node.parts[0])
      end

      # Something asserted to be true, read for what it compares.
      def truth(node, expression)
        if expression.type == :compare && expression.parts[1].size == 1
          left, operators, rights = expression.parts
          return made(node, "assert #{operators.first}", [left, rights.first], %i[subject expected])
        end

        made(node, 'assert', [expression], %i[subject])
      end

      def made(node, method, parts, sides)
        forms = parts.map(&:form)
        Assertion.new(method: method, arguments: parts.map { |part| @tree.text(part) }, source: @tree.text(node),
          forms: forms, form: [method, *forms], sides: sides, names: [])
      end
    end
  end
end

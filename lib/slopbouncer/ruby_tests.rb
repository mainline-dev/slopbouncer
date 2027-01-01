# frozen_string_literal: true

require 'prism'
require_relative 'form'

module Slopbouncer
  # Reads a Ruby test file into a table of its tests: each test's full name,
  # the assertions it makes, whether it is marked to be skipped, and its body.
  # It reads the code and never runs it.
  module RubyTests
    # hooked: a hook in one of the test's groups makes an assertion for it.
    # form: what the body parses to, however it is written.
    # skips: in how many ways it is kept from running: each skip or pending
    # in it or beside its name, each group round it that is skipped, and
    # each if or unless wrapped round it.
    Test = Struct.new(:name, :assertions, :skipped, :body, :hooked, :form, :skips, keyword_init: true)
    # arguments and source are as written, for showing. forms and form are
    # what the same things parse to, for telling whether anything changed.
    # sides says which side of the assertion each argument is on, :expected
    # or :subject, where the reader knows the assertion. names are the
    # methods it calls and the symbols it names, as assert_predicate order,
    # :paid? names paid?.
    Assertion = Struct.new(:method, :arguments, :source, :forms, :form, :sides, :names, keyword_init: true)

    # The assertions whose sides the reader knows, and where each argument
    # sits: what is expected, or the subject, the thing being checked. An
    # argument past the end of its list, such as the message shown when the
    # assertion fails, is on no side it knows.
    SIDES = {
      %i[assert_equal refute_equal assert_same refute_same assert_match refute_match
         assert_instance_of refute_instance_of assert_kind_of refute_kind_of] => %i[expected subject],
      %i[assert_in_delta refute_in_delta assert_in_epsilon refute_in_epsilon] => %i[expected subject expected],
      %i[assert_includes refute_includes assert_predicate refute_predicate
         assert_respond_to refute_respond_to] => %i[subject expected],
      %i[assert_operator refute_operator] => %i[subject expected expected],
      %i[assert refute assert_nil refute_nil assert_empty refute_empty] => %i[subject]
    }.flat_map { |names, sides| names.map { |name| [name, sides] } }.to_h.freeze
    # Assertions whose every argument is what is expected: the subject of
    # _(total).must_equal 5 is what must_equal is called on.
    ALL_EXPECTED = /\A(must|wont)_|\Aassert_raises\z/

    GROUPS = %i[describe context feature shared_examples shared_examples_for shared_context].freeze
    SKIPPED_GROUPS = %i[xdescribe xcontext xfeature].freeze
    TESTS = %i[it test specify scenario example].freeze
    SKIPPED_TESTS = %i[xit xtest xspecify xscenario xexample].freeze
    # RSpec lets a test go without a name: it { is_expected.to be_valid }
    UNNAMED = %i[it specify].freeze
    SKIPS = %i[skip pending].freeze
    # What a group runs around each of its tests. A hook can hold the
    # assertion for all of them: after { expect(request).to have_been_made }
    HOOKS = %i[before after around].freeze
    ASSERTION = /\A(assert|refute|must|wont)(_|\z)|\A(expect|flunk)\z/
    # An RSpec expectation: expect(total).to eq(5), is_expected.not_to be_nil,
    # expect_any_instance_of(Till).to receive(:charge), and the older
    # total.should eq(5).
    SUBJECTS = %i[expect is_expected expect_any_instance_of].freeze
    DIRECTIONS = %i[to not_to to_not].freeze
    SHOULDS = %i[should should_not].freeze

    # helpers: the project's own method names that count as assertions.
    def self.in(source, helpers: [])
      Reader.new(helpers).read(Prism.parse(source).value)
    end

    # For each test in a file, the names its assertions go through: the
    # methods they call and the symbols they name. This is all that is
    # needed to count the tests that assert through a helper, and it is
    # read without working out what anything parses to, which is most of
    # the cost of reading a file.
    def self.through(source, helpers: [])
      Reader.new(helpers, names_only: true).read(Prism.parse(source).value).map { |test| test.assertions.flat_map(&:names) }
    end

    # Where a file stops parsing, as "line 3: expected an `end`", or nil
    # when it parses.
    def self.unreadable(source)
      error = Prism.parse(source).errors.first
      "line #{error.location.start_line}: #{error.message}" if error
    end

    # The methods a file defines, other than tests written as methods, each
    # with what it parses to.
    def self.methods_in(source)
      found = {}
      walk = lambda do |node|
        found[node.name.to_s] = Form.of(node) if node.is_a?(Prism::DefNode) && !node.name.start_with?('test_')
        node.compact_child_nodes.each { |child| walk.call(child) }
      end
      walk.call(Prism.parse(source).value)
      found
    end

    # Walks the syntax tree, keeping the names of the groups it is inside.
    class Reader
      # names_only: read each assertion for its names alone.
      def initialize(helpers, names_only: false)
        @names_only = names_only
        @helpers = helpers.map(&:to_sym)
        @tests = []
        @groups = []
        @skipping = 0
        @guarding = 0
        @hooked = 0
      end

      def read(node)
        visit(node)
        @tests
      end

      private

      def visit(node)
        return unless node

        case node
        when Prism::ClassNode, Prism::ModuleNode then inside(node.constant_path.slice) { visit(node.body) }
        when Prism::DefNode then node.name.start_with?('test_') ? test(node.name.to_s, node.body) : visit(node.body)
        when Prism::CallNode then call(node)
        when Prism::IfNode, Prism::UnlessNode then guarded { node.compact_child_nodes.each { |child| visit(child) } }
        else node.compact_child_nodes.each { |child| visit(child) }
        end
      end

      # Tests under an if or an unless, such as if RUBY_VERSION >= '3.2',
      # or with one hung on their end, run only where it holds.
      def guarded
        @guarding += 1
        yield
      ensure
        @guarding -= 1
      end

      def call(node)
        label = label(node)
        if unnamed_test?(node) then test(tidy(node.block.body || node.block), node.block)
        elsif hook?(node) then hook(node)
        elsif !(node.block && label) then node.compact_child_nodes.each { |child| visit(child) }
        elsif GROUPS.include?(node.name) then inside(label, node.block, skipped: marked_skipped?(node)) { visit(node.block) }
        elsif SKIPPED_GROUPS.include?(node.name) then inside(label, node.block, skipped: true) { visit(node.block) }
        elsif TESTS.include?(node.name) then test(label, node.block, skipped: marked_skipped?(node))
        elsif SKIPPED_TESTS.include?(node.name) then test(label, node.block, skipped: true)
        else node.compact_child_nodes.each { |child| visit(child) }
        end
      end

      # What a group or test is called: its first argument, as written, and
      # any descriptions straight after it, as in describe Basket, '#total'.
      def label(node)
        first, *rest = node.arguments&.arguments.to_a
        return unless first

        more = rest.take_while { |argument| argument.is_a?(Prism::StringNode) }
        [first, *more].map { |argument| argument.respond_to?(:unescaped) ? argument.unescaped : argument.slice }.join(' ')
      end

      # A test in a group with a body and no name. It is known by its body.
      def unnamed_test?(node)
        UNNAMED.include?(node.name) && node.receiver.nil? && node.arguments.nil? &&
          node.block.is_a?(Prism::BlockNode) && @groups.any?
      end

      # RSpec marks a group or test to be skipped beside its name:
      # it 'adds up', :skip do, or it 'adds up', pending: 'later' do.
      def marked_skipped?(node)
        node.arguments&.arguments.to_a.drop(1).any? do |argument|
          case argument
          when Prism::SymbolNode then skip_mark?(argument)
          when Prism::KeywordHashNode, Prism::HashNode then argument.elements.any? { |pair| skip_pair?(pair) }
          end
        end
      end

      def skip_mark?(node)
        node.is_a?(Prism::SymbolNode) && SKIPS.include?(node.unescaped.to_sym)
      end

      def skip_pair?(pair)
        pair.is_a?(Prism::AssocNode) && skip_mark?(pair.key) &&
          !pair.value.is_a?(Prism::FalseNode) && !pair.value.is_a?(Prism::NilNode)
      end

      def inside(name, block = nil, skipped: false)
        hooked = asserting_hook?(block)
        @groups.push(name)
        @skipping += 1 if skipped
        @hooked += 1 if hooked
        yield
      ensure
        @hooked -= 1 if hooked
        @skipping -= 1 if skipped
        @groups.pop
      end

      def hook?(node)
        hook_shape?(node) && @groups.any?
      end

      # A hook that makes assertions is read as a test of its own, so an
      # assertion it loses is flagged once and not for every test it covers.
      def hook(node)
        assertions = assertions_in(calls_in(node.block))
        return if assertions.empty?
        return @tests << Test.new(assertions: assertions) if @names_only

        @tests << Test.new(name: [*@groups, "#{node.name} hook"].join(' '), assertions: assertions,
          skipped: @skipping.positive?, body: body_of(node.block), hooked: false, form: Form.of(inner(node.block)))
      end

      # Whether a group has, among its own lines, a hook that asserts.
      def asserting_hook?(block)
        lines = block.is_a?(Prism::BlockNode) && block.body.is_a?(Prism::StatementsNode) ? block.body.body : []
        lines.any? { |line| line.is_a?(Prism::CallNode) && hook_shape?(line) && assertions_in(calls_in(line.block)).any? }
      end

      def hook_shape?(node)
        HOOKS.include?(node.name) && node.receiver.nil? && node.block.is_a?(Prism::BlockNode)
      end

      def test(name, body, skipped: false)
        calls = calls_in(body)
        return @tests << Test.new(assertions: assertions_in(calls)) if @names_only

        @tests << Test.new(
          name:       [*@groups, name].join(' '),
          assertions: assertions_in(calls),
          skipped:    skipped || @skipping.positive? || calls.any? { |call| call.receiver.nil? && SKIPS.include?(call.name) },
          skips:      (skipped ? 1 : 0) + @skipping + @guarding + calls.count { |call| call.receiver.nil? && SKIPS.include?(call.name) },
          body:       body_of(body),
          hooked:     @hooked.positive?,
          form:       Form.of(inner(body))
        )
      end

      # Every call in some code, outermost first, in the order written.
      def calls_in(node, found = [])
        return found unless node

        found << node if node.is_a?(Prism::CallNode)
        node.compact_child_nodes.each { |child| calls_in(child, found) }
        found
      end

      # The assertions among a test's calls, in the order they are written.
      # An RSpec expectation is read whole, so the expect inside it is not
      # counted a second time.
      def assertions_in(calls)
        expectations = calls.select { |call| expectation?(call) }
        inside = expectations.map(&:receiver)
        plain = calls.select { |call| assertion?(call) && inside.none? { |subject| subject.equal?(call) } }
        (expectations + plain).sort_by { |call| call.location.start_offset }
                              .map { |call| expectation?(call) ? expectation(call) : assertion(call) }
      end

      def assertion?(call)
        call.name.match?(ASSERTION) || @helpers.include?(call.name)
      end

      def assertion(node)
        parts = node.arguments&.arguments.to_a
        made(node, node.name.to_s, parts, sides_of(node.name, parts.size))
      end

      def sides_of(name, count)
        return Array.new(count, :expected) if name.match?(ALL_EXPECTED)

        SIDES.fetch(name, [])
      end

      def expectation?(call)
        return !call.arguments.nil? if SHOULDS.include?(call.name)

        subject = call.receiver
        DIRECTIONS.include?(call.name) && subject.is_a?(Prism::CallNode) &&
          SUBJECTS.include?(subject.name) && subject.receiver.nil?
      end

      # An expectation as an assertion: what it is about, then what the
      # matcher expects. A plain matcher such as eq(5) gives its own
      # arguments, so an edited value shows as 5 → 6. A matcher built from
      # several calls, such as change { total }.by(1), is taken whole.
      def expectation(node)
        matcher = node.arguments&.arguments&.first
        plain = matcher.is_a?(Prism::CallNode) && matcher.receiver.nil? && matcher.block.nil?
        expected = plain ? matcher.arguments&.arguments.to_a : [matcher].compact
        subject = subject_of(node)
        made(node, [(node.receiver.name if about_a_subject?(node)), node.name, (matcher.name if plain)].compact.join(' '),
          subject + expected, [:subject] * subject.size + [:expected] * expected.size)
      end

      def made(node, method, parts, sides)
        return Assertion.new(names: names_in(node)) if @names_only

        Assertion.new(method: method, arguments: parts.map { |part| tidy(part) }, source: tidy(node),
          forms: parts.map { |part| Form.of(part) }, form: Form.of(node), sides: sides, names: names_in(node))
      end

      def names_in(node)
        calls_in(node).map { |call| call.name.to_s } + symbols_in(node)
      end

      def symbols_in(node, found = [])
        found << node.unescaped if node.is_a?(Prism::SymbolNode)
        node.compact_child_nodes.each { |child| symbols_in(child, found) }
        found
      end

      def about_a_subject?(node)
        DIRECTIONS.include?(node.name)
      end

      # What an expectation is about: expect's arguments or block, or what
      # should was called on.
      def subject_of(node)
        subject = node.receiver
        return [subject].compact unless about_a_subject?(node)

        [*subject.arguments&.arguments.to_a, subject.block].compact
      end

      def tidy(node)
        node.slice.split.join(' ')
      end

      # The lines inside a test, without its opening and closing lines.
      def body_of(node)
        inner = inner(node)
        inner ? inner.slice.lines.map(&:strip).reject(&:empty?) : []
      end

      def inner(node)
        node.is_a?(Prism::BlockNode) ? node.body : node
      end
    end
  end
end

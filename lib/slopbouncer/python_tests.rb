# frozen_string_literal: true

require_relative 'python_syntax'

module Slopbouncer
  # Reads a Python test file into a table of its tests, as RubyTests does for
  # Ruby: each test's full name, the assertions it makes, whether it is
  # marked to be skipped, and its body. A test is a function or method whose
  # name starts with test, as pytest and unittest both find them.
  module PythonTests
    # One check a test makes. Besides what RubyTests gives an assertion, it
    # can be asked for its form with each variable of the test replaced by
    # what the test set it to, so that a check reads the same after a
    # variable is renamed, pulled out of it or put back in line.
    class Assertion
      attr_reader :method, :arguments, :source, :forms, :form, :sides, :names

      # How far a variable set from another variable is followed.
      DEPTH = 8

      # either_way: the check is the same with its sides swapped, as
      # total == 5 is 5 == total, so its form holds them in an order of
      # their own. bound: what each variable of the test is set to, and
      # where, and at: where in the test the assertion stands, so a variable
      # set more than once is read as it was last set before the assertion.
      def initialize(method:, arguments:, source:, forms:, sides:, names:, bound: {}, at: 0, either_way: false)
        @method = method
        @arguments = arguments
        @source = source
        @forms = forms
        @sides = sides
        @names = names
        @bound = bound
        @at = at
        @either_way = either_way
        @form = [method, *ordered(forms)]
      end

      def unfolded
        @unfolded ||= @bound.empty? ? @form : [@method, *ordered(@forms.map { |form| unfold(form, @at, 0) })]
      end

      private

      def ordered(forms)
        @either_way ? forms.sort_by(&:hash) : forms
      end

      # A name is replaced by what it was last set to before the place it
      # is read, and the names in that by what they were set to before it.
      def unfold(form, at, depth)
        return form unless form.is_a?(Array)

        if form.size == 2 && form[0] == :name && depth < DEPTH
          place, given = @bound[form[1]]&.reverse_each&.find { |set_at, _| set_at < at }
          return unfold(given, place, depth + 1) if given
        end
        form.map { |part| unfold(part, at, depth) }
      end
    end

    # What a test's own source says: the assertions it makes, its body as a
    # number for each statement, the same for the same statement however it
    # was written, and whether its body or its decorators skip it. form is
    # what a change must alter to have touched the test: its whole body, or
    # for a test that asserts nothing, only the calls it makes, since those
    # are all it checks. A change leaves most of a file's tests as they
    # were, so what is read from a test's source before the change is kept
    # and used again for the same source after it.
    Written = Struct.new(:assertions, :body, :skipped, :form)

    # One test, as Compare reads it.
    class Test
      attr_reader :name, :skipped, :hooked, :skips

      # skips: in how many ways it is kept from running: each decorator,
      # call or raise that skips it, each condition joined with or in one,
      # each skip of its class or file, and each if wrapped round it.
      def initialize(name:, written:, skipped:, hooked:, skips: 0)
        @name = name
        @written = written
        @skipped = skipped
        @hooked = hooked
        @skips = skips
      end

      def assertions
        @written.assertions
      end

      def body
        @written.body
      end

      def form
        @written.form
      end
    end

    # How many tests' sources are kept before the oldest are let go, and
    # how many files' functions.
    KEPT = 4000
    KEPT_FILES = 600
    @kept = {}
    @functions = {}

    # What was read from this source, in this setting, or what the block
    # reads from it now.
    def self.kept(key)
      @kept.fetch(key) do
        @kept.shift while @kept.size >= KEPT
        @kept[key] = yield
      end
    end

    # helpers: the project's own function names that count as assertions.
    def self.in(source, helpers: [])
      Reader.new(PythonSyntax.parse(source), helpers).read
    rescue PythonSyntax::Error
      []
    end

    # For each test in a file, the names its assertions go through.
    # They are read without working out what anything parses to, which is
    # most of the cost of reading a file, and are not kept.
    def self.through(source, helpers: [])
      Reader.new(PythonSyntax.parse(source), helpers, names_only: true).read.map { |test| test.assertions.flat_map(&:names) }
    rescue PythonSyntax::Error
      []
    end

    # Where a file stops parsing, as "line 3: invalid syntax", or nil when
    # it parses. A file this reader trips over, through a fault of its own,
    # is reported the same way and not half read: it was not checked.
    def self.unreadable(source)
      reader = Reader.new(PythonSyntax.parse(source), [])
      reader.read
      # A changed file is asked about its functions later, when its tree may
      # have been let go, so they are read from it now.
      @functions.shift while @functions.size >= KEPT_FILES
      @functions[source] = reader.functions
      nil
    rescue PythonSyntax::Error => e
      e.message
    rescue StandardError, SystemStackError => e
      "line 1: Slopbouncer could not read this file (#{e.class})"
    end

    # The functions a file defines, other than tests, each with what it
    # parses to: what it takes and what it does, without its description,
    # its decorators or its types, and with each assertion in it read as
    # the check it makes.
    def self.methods_in(source)
      @functions.fetch(source) { Reader.new(PythonSyntax.parse(source), []).functions }
    rescue PythonSyntax::Error, StandardError, SystemStackError
      {}
    end

    # The name the reader gives an assertion a project's settings name, so
    # that assertEqual declared equivalent to a helper is the check
    # assertEqual is read as.
    def self.named(name)
      key = name.delete('_').downcase
      if Reader::TRUE.include?(key) then 'assert'
      elsif Reader::FALSE.include?(key) then 'assert not'
      elsif Reader::COMPARISONS.key?(key) then "assert #{Reader::COMPARISONS.fetch(key)}"
      elsif Reader::NOTHING.key?(key) then "assert #{Reader::NOTHING.fetch(key)}"
      else Reader::INSTANCES[key] || Reader::RAISES[key] || Reader::ALIASES[key] || name
      end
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

      # Names that assert: assertEqual, assert_called_once_with, failUnless
      # and fail, and pytest's raises and warns.
      ASSERTS = /\A_*assert(?!ion)|\A_*fail(?:If|Unless)|\A(?:fail|raises|warns|deprecated_call|eq_|ok_)\z/
      # Names that assert when the call is a whole statement or what a with
      # block is given, and may be anything else when it is not: a project's
      # check_total() and verify_receipt(), expect_warnings() and
      # raises_declined(), does_not_raise(), the short names SQLAlchemy's
      # tests use, and what pytester asks of output.
      STATED = /\A_*(?:[Cc]heck|[Vv]erify|[Ee]xpect|[Rr]aises|[Ww]arns)(?![a-z])|\A(?:does_not_raise|not_raises)\z|\A(?:eq|ne|is|is_not|in|not_in|le|lt|ge|gt)_\z|
                \Ais_(?:true|false|none|not_none|not|instance_of)\z|\Anot_in\z|\A(?:no_)?(?:fnmatch|re_match)_lines?(?:_random)?\z/x
      # Calls that start a chain which is one assertion: Playwright's
      # expect(total).to_have_text('5'), assertpy's assert_that(total).is_equal_to(5).
      CHAINS = /\A(?:expect|assert_that|expect_that)\z/
      # A table of more rows than this is not read row by row.
      ROWS = 200
      # Names for a column of a table that say it holds what is expected.
      EXPECTED = /expect|want|result|output|outcome|answer|should|error|exception|raises|status|\A(?:exp|out|res|ret)\z/i
      # Decorators that switch a test off, or let it fail: skip, skipif,
      # skipIf, skipUnless, skipUnlessDBFeature, xfail, expectedFailure.
      SKIP_MARK = /\Askip|\Axfail\z|\AexpectedFailure\z/i
      SKIP_CALLS = %w[skip skipTest xfail importorskip].freeze
      SKIPPERS = %w[pytest test unittest nose self cls].freeze
      # What a mock is asked about how it was called, and what pytester's
      # output is asked about its lines.
      ASKED = /\Aassert_(?:called|not_called|any_call|has_calls|awaited|not_awaited|any_await|has_awaits)|
               \A(?:no_)?(?:fnmatch|re_match)_lines?(?:_random)?\z/x
      # Arguments that only word the failure.
      MESSAGES = %w[msg err_msg].freeze
      # Assertions known by name, each under its name in small letters with
      # no underscores, so assertEqual and nose's assert_equal are one.
      TRUE = %w[asserttrue assert failunless ok istrue].freeze
      FALSE = %w[assertfalse failif isfalse].freeze
      COMPARISONS = {
        %w[assertequal assertequals failunlessequal eq assertlistequal assertdictequal asserttupleequal assertsetequal
           assertsequenceequal assertmultilineequal] => '==',
        %w[assertnotequal assertnotequals failifequal ne] => '!=',
        %w[assertis is] => 'is', %w[assertisnot isnot] => 'is not', %w[assertin in] => 'in', %w[assertnotin notin] => 'not in',
        %w[assertgreater gt] => '>', %w[assertgreaterequal ge] => '>=', %w[assertless lt] => '<', %w[assertlessequal le] => '<='
      }.flat_map { |keys, operator| keys.map { |key| [key, operator] } }.to_h.freeze
      NOTHING = { 'assertisnone' => 'is', 'isnone' => 'is', 'assertisnotnone' => 'is not', 'isnotnone' => 'is not' }.freeze
      INSTANCES = { 'assertisinstance' => 'assert isinstance', 'isinstanceof' => 'assert isinstance',
                    'assertnotisinstance' => 'assert not isinstance' }.freeze
      RAISES = { 'assertraises' => 'raises', 'failunlessraises' => 'raises', 'raises' => 'raises', 'assertraisesregex' => 'raises',
                 'assertraisesregexp' => 'raises', 'assertwarns' => 'warns', 'warns' => 'warns', 'assertwarnsregex' => 'warns' }.freeze
      # Older names for assertions that are not comparisons.
      ALIASES = { 'assertalmostequals' => 'assertAlmostEqual', 'failunlessalmostequal' => 'assertAlmostEqual',
                  'assertnotalmostequals' => 'assertNotAlmostEqual', 'failifalmostequal' => 'assertNotAlmostEqual',
                  'assertregexpmatches' => 'assertRegex', 'assertnotregexpmatches' => 'assertNotRegex',
                  'assertitemsequal' => 'assertCountEqual' }.freeze
      EQUALITY = /(?:equals?|close)\z/
      SIDES = {
        %w[assertregex assertnotregex assertregexpmatches assertnotregexpmatches] => %i[subject expected],
        %w[assertlogs assertnologs assertraisesmessage assertwarnsmessage] => %i[expected expected],
        %w[assertnumqueries] => %i[expected],
        %w[assertcontains assertnotcontains assertredirects asserttemplateused asserttemplatenotused assertformerror
           assertstartswith assertendswith asserthasattr] => %i[subject expected],
        %w[assertinhtml assertdictcontainssubset] => %i[expected subject]
      }.flat_map { |keys, sides| keys.map { |key| [key, sides] } }.to_h.freeze
      # None, for an assertion that names it without writing it, as
      # assertIsNone does.
      NONE = Node.new(:const, [:None], -1, -1)

      # Every function defined at the top of a file, in its classes, and in
      # the blocks round them. Functions inside functions are not looked for.
      def self.definitions(statements, &block)
        statements.each do |statement|
          case statement.type
          when :def then yield statement
          when :class then definitions(statement.parts[2], &block)
          else blocks_of(statement).each { |inner| definitions(inner, &block) }
          end
        end
      end

      # The blocks of statements a compound statement holds.
      def self.blocks_of(statement)
        case statement.type
        when :if, :while then statement.parts[1, 2]
        when :for then statement.parts[2, 2]
        when :with then [statement.parts[1]]
        when :try
          body, handlers, otherwise, final = statement.parts
          [body, *handlers.map { |handler| handler.parts[2] }, otherwise, final]
        else []
        end
      end

      # The names a file's imports give other names to, each with what it
      # was called where it came from: B is Basket after
      # from shop import Basket as B, and cash is money after
      # import shop.money as cash.
      def self.aliases_in(statements, found = {})
        statements.each do |statement|
          case statement.type
          when :import, :from
            statement.parts.last.each do |name|
              original, given = name.split(' as ', 2)
              found[given] = original.split('.').last if given && given != original
            end
          else blocks_of(statement).each { |inner| aliases_in(inner, found) }
          end
        end
        found
      end

      # A string on its own at the top of a function describes it, as a
      # comment does.
      def self.described?(statement)
        statement&.type == :expr && statement.parts[0].type == :str
      end

      # An assertion read for nothing but the names it goes through.
      Named = Struct.new(:names)

      # names_only: read each assertion for its names alone.
      def initialize(tree, helpers, names_only: false)
        @names_only = names_only
        @tree = tree
        @helpers = helpers.map(&:to_s)
        @tests = []
        @groups = []
        @skipping = 0
        @guarding = 0
        @file_skips = 0
        @given = []
        @checking = []
        @stated = {}.compare_by_identity
        @chained = {}.compare_by_identity
        @linked = {}.compare_by_identity
        @made = {}.compare_by_identity
        @blocks = {}.compare_by_identity
        @bound = {}
        @tables = {}
        @set = {}
      end

      def read
        body = @tree.root.parts[0]
        PythonSyntax::Same.aliases = aliases = Reader.aliases_in(body)
        @skipping += 1 if marks_set_in?(body)
        @file_skips = file_skips(body)
        @checking = checking_in(body)
        @tables = tables_in(body)
        # What a test's source is read in the light of: the same source can
        # read differently in a file with other helpers, tables and imports.
        @setting = [@helpers, @checking, @tables.transform_values(&:form), aliases].hash unless @names_only
        visit(body)
        @tests
      ensure
        PythonSyntax::Same.aliases = {}
      end

      # What each function that is not a test takes and does.
      def functions
        body = @tree.root.parts[0]
        PythonSyntax::Same.aliases = Reader.aliases_in(body)
        @checking = checking_in(body)
        found = {}
        Reader.definitions(body) do |definition|
          name, takes, statements = definition.parts
          # Python calls __init__ and its like itself: no test asserts through one by name.
          next if name.start_with?('test') || name.match?(/\A__\w+__\z/)

          statements = statements.drop(1) if Reader.described?(statements.first)
          @given = []
          @bound = {}
          examine(statements)
          found[name] = [PythonSyntax.form(takes), keys(statements, [])]
        end
        found
      ensure
        PythonSyntax::Same.aliases = {}
      end

      private

      # Tests are looked for at the top of the file and in classes, and in
      # the blocks round them, such as if sys.platform == 'linux':.
      def visit(statements)
        statements.each do |statement|
          case statement.type
          when :def then test(statement) if statement.parts[0].start_with?('test')
          when :class then group(statement)
          when :if then guarded { Reader.blocks_of(statement).each { |block| visit(block) } }
          else Reader.blocks_of(statement).each { |block| visit(block) }
          end
        end
      end

      # Tests under an if, such as if sys.version_info >= (3, 8):, run only
      # where it holds.
      def guarded
        @guarding += 1
        yield
      ensure
        @guarding -= 1
      end

      # How many statements at the top of a file skip all of it:
      # pytest.importorskip('tills'), pytest.skip(..., allow_module_level=True)
      # and raise SkipTest, on their own or under an if or a try.
      def file_skips(statements)
        statements.sum do |statement|
          case statement.type
          when :expr, :assign, :annotated
            value = statement.parts.last
            value&.type == :call && skips?(value) ? 1 : 0
          when :raise then skips?(statement) ? 1 : 0
          when :def, :class then 0
          else Reader.blocks_of(statement).sum { |block| file_skips(block) }
          end
        end
      end

      # In how many ways a test's decorators skip it. A condition that is
      # one thing or another counts once for each, so that one widened with
      # or counts as one more.
      def ways_marked(node)
        node.parts[3].sum do |decorator|
          next 0 unless skip_mark?(decorator)

          condition = decorator.parts[1].find { |argument| argument.type != :keyword } if decorator.type == :call
          condition ? alternatives(condition) : 1
        end
      end

      def alternatives(condition)
        condition.type == :or ? condition.parts.sum { |part| alternatives(part) } : 1
      end

      # A class of tests. Rows it is parametrized with are given to every
      # test in it, so they are read once, as a test of their own named
      # after the class, and a row it loses is flagged once.
      def group(node)
        inside(node.parts[0], skipped: marked_skipped?(node)) do
          rows = @names_only ? [] : rows_of(node)
          if rows.any?
            @tests << Test.new(name: [*@groups, 'parametrize'].join(' '), written: Written.new(rows, [], 0, []),
              skipped: false, hooked: false)
          end
          visit(node.parts[2])
        end
      end

      # The lists the file keeps under a name of their own, at its top,
      # which a test can take its rows from: TOTALS = [((2, 3), 5), ...].
      def tables_in(body)
        named = Hash.new { |found, name| found[name] = [] }
        body.each do |statement|
          target, value = statement.parts if statement.type == :annotated
          targets, value = statement.parts if statement.type == :assign
          target = targets.first if targets&.size == 1
          named[target.parts[0]] << value if target&.type == :name && value
        end
        named.select { |_name, values| values.size == 1 && %i[list tuple dict].include?(values.first.type) }.transform_values(&:first)
      end

      # The rows a test or class is parametrized with, each as a check:
      # @pytest.mark.parametrize('items, expected', [((2, 3), 5), ((), 0)]).
      def rows_of(node)
        node.parts[3].flat_map { |decorator| table(decorator) }
      end

      def table(decorator)
        columns, values, names = parametrized(decorator)
        return [] unless values

        label = "parametrize #{columns ? columns.join(', ') : @tree.text(names)}"
        values = @tables.fetch(values.parts[0], values) if values.type == :name
        # Rows that are worked out when the tests run, or too many to compare
        # one with another, are read as one thing that changed or did not.
        return [made(values, 'parametrize', [values], [])] unless columns && %i[list tuple].include?(values.type)
        return [] if values.parts[0].size > ROWS

        values.parts[0].filter_map { |row| row(row, label, columns) }
      end

      # The columns and rows a parametrize decorator names, if it is one.
      def parametrized(decorator)
        return unless decorator.type == :call && called_name(decorator) == 'parametrize'

        plain, keywords = decorator.parts[1].partition { |argument| argument.type != :keyword }
        names = plain[0] || keywords.find { |keyword| keyword.parts[0] == 'argnames' }&.parts&.last
        values = plain[1] || keywords.find { |keyword| keyword.parts[0] == 'argvalues' }&.parts&.last
        [columns_of(names), values, names] if names && values
      end

      # The names a table gives its columns: 'items, expected', or a list
      # of names.
      def columns_of(names)
        written = if names.type == :str then names.form.last.split(',')
                  elsif %i[list tuple].include?(names.type) && names.parts[0].all? { |name| name.type == :str }
                    names.parts[0].map { |name| name.form.last }
                  end
        written&.map { |name| name.to_s.dup.force_encoding(Encoding::UTF_8).scrub.strip }
      end

      # One row. pytest.param((), 0, id='empty') is the row ((), 0), and one
      # marked to be skipped or expected to fail is no longer a row. A
      # column whose name says it is what to expect holds expected values,
      # and failing that the last column does.
      def row(row, label, columns)
        cells = cells_of(row, columns)
        cells && checked_row(@tree.text(row), cells, label, columns, 'parametrize')
      end

      def cells_of(row, columns)
        if row.type == :call && called_name(row) == 'param'
          return if row.parts[1].any? { |argument| argument.type == :keyword && argument.parts[0] == 'marks' && skipping_marks?(argument.parts[1]) }

          row.parts[1].reject { |argument| argument.type == :keyword }
        elsif columns.size > 1 && %i[tuple list].include?(row.type) then row.parts[0]
        else [row]
        end
      end

      # A row that does not line up with the columns is read whole, as one
      # value on no side.
      def checked_row(shown, cells, label, columns, method)
        lined_up = cells.size == columns.size
        forms = lined_up ? cells.map(&:form) : [cells.map(&:form)]
        Assertion.new(method: method, arguments: lined_up ? cells.map { |cell| @tree.text(cell) } : [shown], source: "#{label}: #{shown}",
          forms: forms, sides: lined_up ? column_sides(columns) : [], names: [])
      end

      def column_sides(columns)
        expected = columns.map { |column| column.match?(EXPECTED) }
        expected[-1] = true if expected.none? && columns.size > 1
        expected.map { |is| is ? :expected : :subject }
      end

      def skipping_marks?(marks)
        (%i[list tuple].include?(marks.type) ? marks.parts[0] : [marks]).any? { |mark| skip_mark?(mark) }
      end

      # The functions in the file, other than tests, that make assertions,
      # themselves or through another of them. A test that calls one checks
      # through it.
      def checking_in(body)
        waiting = []
        Reader.definitions(body) { |definition| waiting << definition unless definition.parts[0].start_with?('test') }
        loop do
          found, waiting = waiting.partition { |definition| asserting?(definition.parts[2]) }
          return @checking if found.empty?

          @checking |= found.map { |definition| definition.parts[0] }
        end
      end

      def asserting?(body)
        each_node(body) { |node| return true if asserts?(node) }
        false
      end

      # Notes what can only be told from where a call stands: that it is a
      # whole statement, or the thing a with block is given, and that it is
      # the end of a chain such as expect(total).to_have_text('5').
      def place(node)
        case node.type
        when :expr, :item
          value = node.parts[0]
          value = value.parts[0] if value.type == :await
          @stated[value] = true if value.type == :call
        when :with then node.parts[0].each { |item| @blocks[item.parts[0]] = node.parts[1] }
        when :call then chain(node) unless @linked.key?(node)
        end
      end

      # A chain is read whole, from the call that starts it, so the calls
      # inside it are not read a second time.
      def chain(node)
        links = [node]
        inner = node.parts[0]
        while inner.type == :attr
          inner = inner.parts[0]
          break unless inner.type == :call

          return joined(node, inner, links) if called_name(inner)&.match?(CHAINS)

          links << inner
          inner = inner.parts[0]
        end
      end

      def joined(node, start, links)
        @chained[node] = [start, links.reverse]
        [start, *links.drop(1)].each { |link| @linked[link] = true }
      end

      def inside(name, skipped: false)
        @groups.push(name)
        @skipping += 1 if skipped
        yield
      ensure
        @skipping -= 1 if skipped
        @groups.pop
      end

      # A test or class is marked to be skipped by a decorator, such as
      # @pytest.mark.skipif(...) or @unittest.expectedFailure, and a class by
      # setting pytestmark in its body as well.
      def marked_skipped?(node)
        node.parts[3].any? { |decorator| skip_mark?(decorator) } || (node.type == :class && marks_set_in?(node.parts[2]))
      end

      # pytestmark = pytest.mark.skip(...), alone or in a list, marks every
      # test in the file or class it is set in.
      def marks_set_in?(body)
        body.any? do |statement|
          next false unless statement.type == :assign && statement.parts[0].any? { |target| name?(target, 'pytestmark') }

          value = statement.parts[1]
          (%i[list tuple].include?(value.type) ? value.parts[0] : [value]).any? { |mark| skip_mark?(mark) }
        end
      end

      def name?(node, name)
        node.type == :name && node.parts[0] == name
      end

      # A mark is known by its last name: skip in pytest.mark.skip(reason='flaky').
      def skip_mark?(mark)
        mark = mark.parts[0] if mark.type == :call
        name = mark.parts.last if %i[name attr].include?(mark.type)
        name.is_a?(String) && name.match?(SKIP_MARK)
      end

      # skip() on its own, or asked of pytest, unittest or the test case:
      # anything else with a method called skip is not skipping the test.
      def skipper?(function)
        return true if function.type == :name

        asked = function.parts[0]
        %i[name attr].include?(asked.type) && SKIPPERS.include?(asked.parts.last)
      end

      # A test's body skips it by calling pytest.skip(), self.skipTest() and
      # their like, or by raising SkipTest.
      def skips?(node)
        case node.type
        when :call then SKIP_CALLS.include?(called_name(node)) && skipper?(node.parts[0])
        when :raise
          raised = node.parts[0]
          raised = raised.parts[0] if raised&.type == :call
          !raised.nil? && %i[name attr].include?(raised.type) && raised.parts.last == 'SkipTest'
        else false
        end
      end

      def test(node)
        return @tests << Test.new(name: nil, written: gone_through(node), skipped: false, hooked: false) if @names_only

        written = PythonTests.kept([@setting, @tree.written(node)]) { written(node) }
        @tests << Test.new(name: [*@groups, node.parts[0]].join(' '), written: written,
          skipped: written.skipped.positive? || @skipping.positive?, hooked: false,
          skips: written.skipped + @skipping + @guarding + @file_skips)
      end

      # A test read only for the names its assertions go through.
      def gone_through(node)
        _name, takes, body = node.parts
        @given = takes.filter_map { |taken| taken.parts[1] } - %w[self cls]
        @bound = {}
        examine(body)
        Written.new(@made.values.flatten, [], 0, [])
      end

      def written(node)
        _name, takes, body = node.parts
        body = body.drop(1) if Reader.described?(body.first)
        @given = takes.filter_map { |taken| taken.parts[1] } - %w[self cls]
        @bound = columns_bound(node)
        skipping = examine(body)
        assertions = rows_of(node) + @made.values.flatten
        lines = keys(body, [])
        Written.new(assertions, lines, skipping + ways_marked(node), assertions.empty? ? run_by(body) : lines)
      end

      # What a test that asserts nothing runs: each call that is a whole
      # statement, and what each with block is given. It passes when these
      # do not raise, so they are what a change to it can weaken.
      def run_by(body)
        found = []
        each_node(body) do |inner|
          found << inner.parts[0].form.hash if inner.type == :item || (inner.type == :expr && inner.parts[0].form.first == :call)
        end
        found
      end

      # Reads a body for the assertions in it, kept by the node that makes
      # each, and for what its variables are set to. Says whether the body
      # skips the test.
      def examine(body)
        asserting = []
        loops = []
        skipping = 0
        @set = {}
        each_node(body) do |inner|
          place(inner)
          bind(inner)
          asserting << inner if asserts?(inner)
          loops << inner if inner.type == :for
          skipping += 1 if skips?(inner)
        end
        @made = {}.compare_by_identity
        asserting.each { |found| @made[found] = assertion(found) }
        loops.each { |loop| @made[loop] = looped(loop) } unless @names_only
        skipping
      end

      # A loop over rows written out in the test, or kept under a name in
      # the test or at the top of the file, that asserts about each row: the
      # rows are checks, as the rows of a parametrized test are.
      def looped(loop)
        target, iterable, body = loop.parts
        each_node(body) { |inner| return rows_looped(target, iterable) if @made.key?(inner) }
        []
      end

      def rows_looped(target, iterable)
        columns = (target.type == :tuple ? target.parts[0] : [target]).map { |name| @tree.text(name) }
        label = "for #{columns.join(', ')}"
        iterable = named(iterable)
        if %i[list tuple].include?(iterable.type) then rows = iterable.parts[0].map { |row| [@tree.text(row), cells_of(row, columns) || [row]] }
        elsif (pairs = pairs_of(iterable)) then rows = pairs.map { |key, value| ["#{@tree.text(key)}: #{@tree.text(value)}", [key, value]] }
        else return []
        end
        return [] if rows.size > ROWS

        rows.map { |shown, cells| checked_row(shown, cells, label, columns, 'for') }
      end

      # What a name stands for, when the test or the file sets it once to
      # something written out.
      def named(node)
        node.type == :name ? set_before(node.parts[0], node.first) || @tables[node.parts[0]] || node : node
      end

      # The names and values of a dictionary looped over with .items().
      def pairs_of(node)
        return unless node.type == :call && node.parts[1].empty? && node.parts[0].type == :attr && node.parts[0].parts[1] == 'items'

        held = named(node.parts[0].parts[0])
        held.parts[0].select(&:first) if held.type == :dict
      end

      # What each variable of a test is set to, and where: by =, by
      # with ... as, or by a for loop. A variable set more than once is read,
      # where it is used, as it was last set before that.
      def bind(node)
        return named_only(node) if @names_only

        case node.type
        when :assign
          node.parts[0].each { |target| bound(target, node.parts[1].form, node.first) }
          set(node.parts[0].first, node.parts[1], node.first) if node.parts[0].size == 1
        when :annotated, :walrus
          return unless node.parts[1]

          bound(node.parts[0], node.parts[1].form, node.first)
          set(node.parts[0], node.parts[1], node.first) if node.type == :annotated
        when :augmented then bound(node.parts[0], nil, node.first)
        when :item then bound(node.parts[1], [:entered, node.parts[0].form], node.first) if node.parts[1]
        when :for then bound(node.parts[0], [:each, node.parts[1].form], node.first)
        end
      end

      # With only names wanted, all that matters of what a variable is set to
      # is the value an assertion given the variable whole would go through.
      def named_only(node)
        case node.type
        when :assign then set(node.parts[0].first, node.parts[1], node.first) if node.parts[0].size == 1
        when :annotated then set(node.parts[0], node.parts[1], node.first) if node.parts[1]
        end
      end

      def bound(target, value, at)
        case target.type
        when :name then (@bound[target.parts[0]] ||= []) << [at, value]
        when :tuple, :list
          target.parts[0].each_with_index { |inner, place| bound(inner, value && [:part, place, value], at) }
        when :star then bound(target.parts[0], value && [:rest, value], at)
        end
      end

      # A name set to a value with =, kept as it was written.
      def set(target, value, at)
        (@set[target.parts[0]] ||= []) << [at, value] if target.type == :name
      end

      # What a name was last set to with = before a place in the test.
      def set_before(name, at)
        @set[name]&.reverse_each&.find { |set_at, _| set_at < at }&.last
      end

      # A value a test is given from its rows is known by the column it
      # comes from, whatever the column is called.
      def columns_bound(node)
        columns = node.parts[3].flat_map { |decorator| parametrized(decorator)&.first || [] }
        columns.each_with_index.to_h { |column, place| [column.b, [[-1, [:column, place]]]] }
      end

      # A number for each statement of a body, in order: for the check it
      # makes when it is an assertion, and otherwise for what it parses to.
      # A block gives a number for its opening line and then those of the
      # statements in it.
      def keys(statements, found)
        statements.each do |statement|
          case statement.type
          when :if, :while then opened(statement, [statement.parts[0].form], found)
          when :for then opened(statement, [statement.parts[0].form, statement.parts[1].form], found)
          when :with then opened(statement, statement.parts[0].map { |item| key_of(item.parts[0]) }, found)
          when :try then opened(statement, [], found)
          when :handler then opened(statement, [PythonSyntax.form(statement.parts[0])], found)
          when :expr then found << key_of(statement.parts[0]).hash
          else found << key_of(statement).hash
          end
        end
        found
      end

      def opened(statement, opening, found)
        found << [statement.type, opening].hash
        case statement.type
        when :handler then keys(statement.parts[2], found)
        when :try
          body, handlers, otherwise, final = statement.parts
          [body, handlers, otherwise, final].each { |block| keys(block, found) }
        else Reader.blocks_of(statement).each { |block| keys(block, found) }
        end
      end

      def key_of(node)
        node = node.parts[0] if node.type == :await
        made = @made[node]
        made ? [:asserts, made.map(&:form)] : node.form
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

      def asserts?(node)
        case node.type
        when :assert then true
        when :call then asserting_call?(node)
        when :raise then failure?(node)
        else false
        end
      end

      def asserting_call?(node)
        return false if @linked.key?(node)
        return true if @chained.key?(node)

        name = called_name(node) or return false
        name.match?(ASSERTS) || @helpers.include?(name) || checks_through?(node, name) || (@stated.key?(node) && name.match?(STATED))
      end

      # A call to a function of the file's own that asserts: check_total(5),
      # or self.check_total(5) for one that is a method.
      def checks_through?(call, name)
        return false unless @checking.include?(name)

        function = call.parts[0]
        function.type == :name || (function.parts[0].type == :name && %w[self cls].include?(function.parts[0].parts[0]))
      end

      # raise AssertionError('not reached') fails the test as pytest.fail does.
      def failure?(node)
        raised = node.parts[0]
        raised = raised.parts[0] if raised&.type == :call
        raised&.type == :name && raised.parts[0] == 'AssertionError'
      end

      # The name a call is made by: total in total(), and in basket.total().
      def called_name(call)
        function = call.parts[0]
        case function.type
        when :name then function.parts[0]
        when :attr then function.parts[1]
        end
      end

      # The checks a node makes. The message an assertion shows when it
      # fails is not part of what it checks. assert paid and sent makes two
      # checks.
      def assertion(node)
        case node.type
        when :assert then truths(node, node.parts[0])
        when :raise then [made(node, 'fail', [], [])]
        else called(node)
        end
      end

      # An assertion made by calling something. One that unittest or nose
      # gives a name to is read as the comparison it makes, so that
      # assertEqual(total, 5) is assert total == 5.
      def called(node)
        return [linked(node)] if @chained.key?(node)

        name = called_name(node)
        key = name.delete('_').downcase
        plain, keywords = node.parts[1].partition { |argument| argument.type != :keyword }
        keywords = keywords.reject { |keyword| MESSAGES.include?(keyword.parts[0]) }
        return [generic(node, name, key, plain, keywords)] if plain.any? { |argument| %i[star double_star].include?(argument.type) }

        if TRUE.include?(key) && plain.any? then truths(node, plain.first)
        elsif FALSE.include?(key) && plain.any? then [truth(node, plain.first, true)]
        elsif COMPARISONS.key?(key) && plain.size >= 2 then [comparing(node, COMPARISONS.fetch(key), plain[0], plain[1])]
        elsif NOTHING.key?(key) && plain.any? then [comparing(node, NOTHING.fetch(key), plain[0], NONE)]
        elsif INSTANCES.key?(key) && plain.size >= 2 then [made(node, INSTANCES.fetch(key), plain.first(2), %i[subject expected])]
        elsif RAISES.key?(key) then raised(node, key, plain, keywords)
        elsif key == 'fail' then [made(node, 'fail', [], [])]
        elsif name.match?(ASKED) && node.parts[0].type == :attr then [asked_of(node, name, plain + keywords)]
        else [generic(node, name, key, plain, keywords)]
        end
      end

      # A block or call that must raise, or warn: what it must raise, what
      # is run to raise it, and as a check of its own, the pattern its
      # message must match if one is given. assertRaises(Declined, pay, card)
      # and with pytest.raises(Declined): pay(card) are one check.
      def raised(node, key, plain, keywords)
        kind = RAISES.fetch(key)
        match = keywords.find { |keyword| keyword.parts[0] == 'match' }&.parts&.last
        match ||= plain[1] if key.include?('regex')
        return [Named.new(names_in(node))] if @names_only

        ran, shown = run_to_raise(node, plain.drop(key.include?('regex') ? 2 : 1))
        expected = plain.first(1)

        check = Assertion.new(method: kind, arguments: expected.map { |part| @tree.text(part) } + [shown].compact, source: @tree.text(node),
          forms: expected.map(&:form) + [ran].compact, sides: expected.map { :expected } + [:subject], names: names_in(node),
          bound: @bound, at: node.first)
        [check, (made(node, "#{kind} match", [match], %i[expected]) if match)].compact
      end

      # What must raise: the block under a with, or the function and
      # arguments handed to the call, read as the call they make. Checks
      # written inside the block are not part of it: they are read on
      # their own.
      def run_to_raise(node, called)
        block = @blocks[node]&.reject { |statement| check?(statement) }
        return [block.map { |statement| ran(statement) }, @tree.text(block.first, block.last)] if block && !block.empty?
        return if called.empty?

        function, *arguments = called
        return spelled(function) if arguments.empty? && function.type == :str

        [[[:expr, [:call, function.form, arguments.map(&:form)]]], "#{@tree.text(function)}(#{arguments.map { |argument| @tree.text(argument) }.join(', ')})"]
      end

      def check?(statement)
        statement = statement.parts[0] if statement.type == :expr
        statement = statement.parts[0] if statement.type == :await
        asserts?(statement)
      end

      # paid = basket.pay(card) under a block that must raise is there for
      # basket.pay(card).
      def ran(statement)
        form = statement.form
        form.first == :assign ? [:expr, form.last] : form
      end

      # pytest once took what must raise as a string of code:
      # pytest.raises(Declined, "basket.pay(card)").
      def spelled(code)
        written = code.form.last
        [PythonSyntax.parse("#{written}\n").root.parts[0].map { |statement| ran(statement) }, written.dup.force_encoding(Encoding::UTF_8).scrub]
      rescue PythonSyntax::Error
        [code.form, @tree.text(code)]
      end

      # What a mock must have been called with, or the lines some output
      # must hold: the mock or the output is the thing checked, and the
      # arguments are what is expected of it.
      def asked_of(node, name, arguments)
        made(node, name, [node.parts[0].parts[0], *arguments], [:subject, *arguments.map { :expected }])
      end

      # expect(total).to_have_text('5'): what expect is given is the thing
      # checked, and what the calls after it are given is what is expected.
      def linked(node)
        start, links = @chained.fetch(node)
        expected = links.flat_map { |link| link.parts[1] }
        made(node, [called_name(start), *links.map { |link| called_name(link) }].join(' '), start.parts[1] + expected,
          start.parts[1].map { :subject } + expected.map { :expected })
      end

      # Any other assertion: its own name, and its arguments as written.
      def generic(node, name, key, plain, keywords)
        made(node, ALIASES.fetch(key, name), plain + keywords, sides_of(key, plain, keywords))
      end

      # Which side each argument is on, where the assertion is known. One
      # named for being equal or close compares its first two arguments, and
      # what follows says how closely, as places=2 does.
      def sides_of(key, plain, keywords)
        compared = if SIDES.key?(key) then SIDES.fetch(key).first(plain.size)
                   elsif key.match?(EQUALITY) && plain.size >= 2 then equal_sides(plain[0], plain[1])
                   else return []
                   end
        compared + Array.new(plain.size + keywords.size - compared.size, :expected)
      end

      def equal_sides(left, right)
        fixed?(left) && !fixed?(right) ? %i[expected subject] : %i[subject expected]
      end

      def truths(node, expression)
        return [truth(node, expression)] unless expression.type == :and

        expression.parts.flat_map { |part| truths(part, part) }
      end

      # Something asserted to be true, or not, read for what it compares.
      # not total == 5 is total != 5, and so on, so each check has one name
      # however it was written.
      def truth(node, expression, negated = false)
        return made(node, 'fail', [], []) if expression.type == :const && expression.parts[0] == (negated ? :True : :False)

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

      # One thing compared with another. Comparing with None, True or False
      # by == is read as is, and so is comparing a type(). Which side is
      # expected is told from the values: the one written out as a constant,
      # or else the one on the right, and for in, the one looked for.
      def comparing(node, operator, left, right, negated = false)
        operator = IDENTITY.fetch(operator, operator) if [left, right].any? { |side| singleton?(side) }
        if MEMBERSHIP.include?(operator)
          right = right.parts[0].parts[0] if keys_of?(right)
          sides = fixed?(right) && !fixed?(left) ? %i[subject expected] : %i[expected subject]
        else sides = equal_sides(left, right)
        end
        made(node, "assert#{' not' if negated} #{operator}", [left, right], sides, either_way: SYMMETRIC.include?(operator))
      end

      # None, True and False, of which there is only one each, and the
      # type() of something, which is compared by is as well as by ==.
      def singleton?(node)
        node.type == :const || (node.type == :call && node.parts[0].type == :name && node.parts[0].parts[0] == 'type')
      end

      # prices.keys(), which holds what prices holds.
      def keys_of?(node)
        node.type == :call && node.parts[1].empty? && node.parts[0].type == :attr && node.parts[0].parts[1] == 'keys'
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
        elsif plain && function.type == :attr && function.parts[1] == 'has_key' && arguments.size == 1
          comparing(node, negated ? 'not in' : 'in', arguments.first, function.parts[0])
        elsif plain && arguments.size == 2 && @tree.text(function) == 're.search'
          made(node, negated ? 'assertNotRegex' : 'assertRegex', arguments.reverse, %i[subject expected])
        elsif plain && function.type == :attr && QUESTIONS.include?(function.parts[1]) && arguments.any?
          made(node, "#{prefix} .#{function.parts[1]}", [function.parts[0], *arguments], [:subject, *arguments.map { :expected }])
        else made(node, prefix, [expression], %i[subject])
        end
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
      #
      # An argument that is only a name the test sets, as result and
      # expected are in assert_frame_equal(result, expected), is read as
      # what it was last set to: the name is the test's own word for it.
      def made(node, method, parts, sides, either_way: false)
        parts = parts.map { |part| (set_before(part.parts[0], node.first) if part.type == :name) || part }
        return Named.new((names_in(node) + parts.flat_map { |part| names_in(part) } + given_to(parts, sides)).uniq) if @names_only

        forms = parts.map(&:form)
        Assertion.new(method: method, arguments: parts.map { |part| @tree.text(part) }, source: @tree.text(node),
          forms: forms, sides: sides, names: (names_in(node) + parts.flat_map { |part| names_in(part) } + given_to(parts, sides)).uniq,
          bound: @bound, at: node.first, either_way: either_way)
      end

      # What an assertion goes through: the functions it calls.
      def names_in(node)
        found = []
        each_node(node) { |inner| found << called_name(inner) if inner.type == :call }
        found.compact
      end

      # The fixtures an assertion takes what it expects from. A test is
      # given its fixtures as arguments, and one named on the expected side
      # of an assertion, as total is in assert basket.total == total, is one
      # the test asserts through. One on the other side only sets up what
      # is checked.
      def given_to(parts, sides)
        return [] if @given.empty?

        found = []
        parts.zip(sides) do |part, side|
          each_node(part) { |inner| found << inner.parts[0] if inner.type == :name && @given.include?(inner.parts[0]) } if side == :expected
        end
        found
      end
    end
  end
end

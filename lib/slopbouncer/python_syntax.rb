# frozen_string_literal: true

require 'strscan'

module Slopbouncer
  # Reads Python source into a syntax tree, in Ruby, so that reading a Python
  # project's tests needs nothing the gem does not bring with it: no Python
  # on the machine, and no Python of the right version. It reads the code and
  # never runs it.
  #
  # It reads what Python 3 allows, up to 3.14, and what Python 2 allowed as
  # well, such as print "total" and except Declined, error, so an old test
  # file is read and not reported as broken. It is more forgiving than
  # Python: it is here to find tests, not to compile them.
  module PythonSyntax
    # Where a file stops making sense, as "line 3: invalid syntax".
    class Error < StandardError; end

    # Raised where reading stops, with the place in the source. Reading
    # sometimes tries one way and then another, so the line is only worked
    # out for the failure that is reported.
    class Stopped < StandardError
      attr_reader :offset

      def initialize(offset, message)
        @offset = offset
        super(message)
      end
    end

    # One piece of the tree: what it is, its parts, and the first and last
    # of the tokens it was read from. A part is a node, a list, a name or
    # nothing.
    class Node
      attr_reader :type, :parts, :first, :last

      def initialize(type, parts, first, last)
        @type = type
        @parts = parts
        @first = first
        @last = last
      end

      # What the node parses to, with everything about how it was written
      # left out: white space, line breaks, comments, brackets round an
      # expression, a trailing comma, a string's quotes and prefix letters, a
      # number's underscores, and the type a variable is annotated with. Two
      # pieces of code with the same form are the same code written two ways.
      #
      # Some things that mean the same are given one form as well, as tools
      # that modernise Python rewrite one into the other: a string filled in
      # with %, with format() or as an f-string, dict() and {}, and so on.
      def form
        @form ||= case @type
                  when :str then Literal.string(@parts)
                  when :num then Literal.number(@parts[0])
                  when :name then [:name, Same.name(@parts[0])]
                  when :annotated then annotated
                  when :await then @parts[0].form
                  when :attr then attribute
                  when :call then Same.call(plain) || plain
                  when :binary then Same.joined(plain) || plain
                  when :raise then raised
                  else plain
                  end
      end

      private

      def plain
        [@type, *@parts.map { |part| PythonSyntax.form(part) }]
      end

      # total: int = 5 is total = 5 with a type beside it.
      def annotated
        target, value = @parts
        value ? [:assign, [target.form], value.form] : [:declared, target.form]
      end

      # raise Declined() with nothing in the brackets is raise Declined.
      def raised
        form = plain
        bare = form[1].is_a?(Array) && form[1].first == :call && form[1][2].empty?
        bare ? [:raise, form[1][1], form[2]] : form
      end

      # self.basket in a method is the basket a function is given, so a test
      # reads the same in a class and out of one.
      def attribute
        inner = @parts[0].form
        return [:name, @parts[1]] if inner == SELF

        form = [:attr, inner, @parts[1]]
        Same::UTC.include?(form) ? [:name, 'UTC'] : form
      end
    end

    SELF = [:name, 'self'].freeze

    # Different spellings of one thing, each given the same form.
    module Same
      # Names Python has kept for what is now OSError.
      NAMES = { 'IOError' => 'OSError', 'EnvironmentError' => 'OSError', 'WindowsError' => 'OSError' }.freeze
      UTF8 = [[:str, 'utf-8'], [:str, 'utf8'], [:str, 'UTF-8'], [:str, 'UTF8']].freeze
      SIX = [:name, 'six'].freeze
      # datetime.timezone.utc, which Python 3.11 also calls datetime.UTC.
      UTC = [[:attr, [:name, 'timezone'], 'utc'], [:attr, [:attr, [:name, 'datetime'], 'timezone'], 'utc'],
             [:attr, [:name, 'datetime'], 'UTC']].freeze
      EMPTY = { 'dict' => [:dict, []], 'list' => [:list, []], 'tuple' => [:tuple, []] }.freeze

      # What a name an import gave another name to was called to begin
      # with, for the file being read: Basket for B after
      # from shop import Basket as B.
      @aliases = {}
      class << self
        attr_accessor :aliases
      end

      def self.name(name)
        NAMES[name] || @aliases[name] || name
      end

      # A call that is another way to write a literal, or to fill in a string.
      def self.call(form)
        _, function, arguments = form
        case function.first
        when :name then built(function[1], arguments)
        when :attr then asked(function[1], function[2], arguments, form)
        end
      end

      # dict() is {}, dict(apple=2) is {'apple': 2}, set([2, 3]) is {2, 3},
      # str('gift') is 'gift', and super(Basket, self) is super().
      def self.built(name, arguments)
        first = arguments.first
        if arguments.empty? then EMPTY[name]
        elsif name == 'super' then [:call, [:name, 'super'], []]
        elsif name == 'dict' && arguments.all? { |argument| argument.first == :keyword }
          [:dict, arguments.map { |_, key, value| [[:str, key], value] }]
        elsif arguments.size > 1 then nil
        elsif %i[generator list_made].include?(first.first) then made(name, first)
        elsif name == 'set' && %i[list tuple].include?(first.first) then [:set, first[1]]
        elsif (name == 'str' && first.first == :str) || (name == 'bytes' && first.first == :bytes) then first
        else marked(name, first)
        end
      end

      # list(...), set(...) and dict(...) round a generator are the
      # comprehension that makes the same thing.
      def self.made(name, generator)
        _, item, clauses = generator
        case name
        when 'list' then [:list_made, item, clauses]
        when 'set' then [:set_made, item, clauses]
        when 'dict' then [:dict_made, *item[1], clauses] if item.first == :tuple && item[1].size == 2
        end
      end

      # u('gift') and b('gift'), which code written for Python 2 and 3 at
      # once used for 'gift' and b'gift'.
      def self.marked(name, text)
        return unless text.first == :str

        if name == 'u' then text
        elsif name == 'b' then [:bytes, text[1]]
        end
      end

      # 'gift'.encode('utf-8') is b'gift', label.encode('utf-8') is
      # label.encode(), and '{} items'.format(count) is f'{count} items'.
      def self.asked(receiver, name, arguments, form)
        case name
        when 'encode', 'decode'
          return unless arguments.empty? || (arguments.size == 1 && UTF8.include?(arguments.first))

          name == 'encode' && receiver.first == :str ? [:bytes, receiver[1]] : [:call, form[1], []]
        when 'format' then Filling.formatted(receiver[1], arguments) if receiver.first == :str
        when 'u', 'b' then marked(name, arguments.first) if receiver == SIX && arguments.size == 1
        end
      end

      # Strings joined with + are one string, filled in where a piece is
      # not text: 'Basket ' + name is f'Basket {name}'. And '%s items' %
      # count is the same string filled in the old way.
      def self.joined(form)
        _, operator, left, right = form
        if operator == :+ then Filling.of(pieces(left) + pieces(right)) if text?(left) || text?(right)
        elsif operator == :% && left.first == :str then Filling.percent(left[1], right.first == :tuple ? right[1] : [right])
        end
      end

      def self.text?(form)
        %i[str filled].include?(form.first)
      end

      def self.pieces(form)
        case form.first
        when :str then [form[1]]
        when :filled then form[1]
        else [[:field, form, '']]
        end
      end
      private_class_method :built, :made, :marked, :asked, :text?, :pieces
    end

    # A string with places filled in, as the text it holds and the
    # expressions that fill it, however it was written.
    module Filling
      # Text and fields as one form. With no fields it is a plain string.
      def self.of(pieces)
        joined = pieces.each_with_object([]) do |piece, kept|
          if piece.is_a?(String) && kept.last.is_a?(String) then kept[-1] += piece
          elsif piece != '' then kept << shown(piece)
          end
        end
        joined.all?(String) ? [:str, joined.join] : [:filled, joined]
      end

      # A field filled with str(count) shows what one filled with count does.
      def self.shown(piece)
        return piece unless piece.is_a?(Array) && piece[2] == ''

        _, value, = piece
        wrapped = value.is_a?(Array) && value.first == :call && value[1] == [:name, 'str'] && value[2].size == 1 && value[2].first.first != :keyword
        wrapped ? [:field, value[2].first, ''] : piece
      end

      # '{} of {}'.format(count, total), with fields numbered, named or
      # neither. Anything cleverer is left as the call it is.
      def self.formatted(text, arguments)
        return if arguments.any? { |argument| %i[star double_star].include?(argument.first) }

        named, placed = arguments.partition { |argument| argument.first == :keyword }
        named = named.to_h { |_, name, value| [name, value] }
        count = -1
        pieces = text.split(/(\{\{|\}\}|\{[^{}]*\})/n).map do |piece|
          next piece[0] if %w[{{ }}].include?(piece)
          next piece unless piece.start_with?('{')
          return nil if piece.include?('}') && piece.count('{}') != 2

          name, shown = piece[1...-1].match(/\A([^!:]*)(.*)\z/mn).captures
          value = if name.empty? then placed[count += 1]
                  elsif name.match?(/\A[0-9]+\z/) then placed[name.to_i]
                  else named[name]
                  end
          return nil unless value

          [:field, value, shown.strip]
        end
        of(pieces)
      end

      # '%s of %s' % (count, total). Only %s, %d and %r are read.
      def self.percent(text, values)
        count = -1
        pieces = text.split(/(%.)/mn).map do |piece|
          next piece unless piece.start_with?('%') && piece.size == 2
          next '%' if piece == '%%'
          return nil unless %w[%s %d %r].include?(piece) && (value = values[count += 1])

          [:field, value, piece == '%r' ? '!r' : '']
        end
        of(pieces) if count == values.size - 1
      end
    end

    def self.form(part)
      case part
      when Node then part.form
      when Array then part.map { |inner| form(inner) }
      else part
      end
    end

    # A parsed file: the top of its tree, and the source it was read from.
    class Tree
      attr_reader :root

      def initialize(root, tokens)
        @root = root
        @tokens = tokens
      end

      # A node as it was written, on one line, or everything from one node
      # to another.
      def text(node, last = node)
        return node.parts[0].to_s if node.first.negative?

        from = @tokens.starts[node.first]
        to = @tokens.starts[last.last] + @tokens.texts[last.last].bytesize
        @tokens.source.byteslice(from, to - from).force_encoding(Encoding::UTF_8).scrub.split.join(' ')
      end

      # A node's source exactly as written, as bytes.
      def written(node)
        from = @tokens.starts[node.first]
        @tokens.source.byteslice(from, @tokens.starts[node.last] + @tokens.texts[node.last].bytesize - from)
      end

      # The logical lines between two tokens, each as its tokens with one
      # space between them, so a statement reads the same however it was
      # wrapped and spaced. A comma before a closing bracket is left out.
      def lines(first, last)
        kinds = @tokens.kinds
        texts = @tokens.texts
        found = []
        line = []
        first.upto(last) do |place|
          case kinds[place]
          when :newline
            found << line.join(' ') unless line.empty?
            line = []
          when :indent, :dedent, :eof then nil
          when :',' then line << ',' unless CLOSERS.key?(kinds[place + 1])
          else line << texts[place]
          end
        end
        found << line.join(' ') unless line.empty?
        found
      end
    end

    KEYWORDS = %w[False None True and as assert break class continue def del elif else except finally for from global if
                  import in is lambda nonlocal not or pass raise return try while with yield]
               .to_h { |word| [word, word.to_sym] }.freeze
    OPERATORS = %w[( ) [ ] { } , : . ; = + - * / % @ & | ^ ~ < > ` ** // << >> ... -> := == != <> <= >=
                   += -= *= /= %= @= &= |= ^= **= //= <<= >>=].to_h { |text| [text, text.to_sym] }.freeze
    OPENERS = { '(': :')', '[': :']', '{': :'}' }.freeze
    CLOSERS = { ')': true, ']': true, '}': true }.freeze

    # The last two files parsed, the two sides of a change, so a file asked
    # about twice is read once.
    KEPT = 2
    @parsed = {}

    # The tree for a source file. Raises Error where it stops parsing.
    def self.parse(source)
      result = @parsed[source] ||= begin
        @parsed.shift if @parsed.size >= KEPT
        read(source)
      end
      raise result if result.is_a?(Error)

      result
    end

    def self.read(source)
      tokens = Tokens.new(source)
      Tree.new(Parser.new(tokens).file, tokens)
    rescue Stopped => e
      Error.new("line #{(tokens ? tokens.source : Tokens.clean(source)).byteslice(0, e.offset).count("\n") + 1}: #{e.message}")
    rescue SystemStackError
      Error.new('line 1: nested too deeply to read')
    end
    private_class_method :read

    # An expression on its own, as the inside of an f-string field is.
    def self.expression(source)
      tokens = Tokens.new("(#{source}\n)")
      Parser.new(tokens).alone
    rescue Stopped, SystemStackError
      nil
    end

    # Strings and numbers as what they mean, however they were spelled.
    module Literal
      ESCAPE = /\\(?:\n|[\\'"abfnrtv]|[0-7]{1,3}|x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8})/n
      SIMPLE = { "\\\n" => '', '\\\\' => '\\', "\\'" => "'", '\\"' => '"', '\\a' => "\a", '\\b' => "\b",
                 '\\f' => "\f", '\\n' => "\n", '\\r' => "\r", '\\t' => "\t", '\\v' => "\v" }.freeze

      # One string, or several written side by side, which Python joins.
      # 'paid', "paid", u'paid' and """paid""" are one string, r'\d' is
      # '\\d', and an f-string with nothing to fill in is a plain string.
      def self.string(texts)
        kind = :str
        pieces = texts.flat_map do |text|
          prefix = text[/\A[A-Za-z]*/].downcase
          width = %w[""" '''].include?(text[prefix.size, 3]) ? 3 : 1
          content = text[(prefix.size + width)...-width]
          raw = prefix.include?('r')
          kind = :bytes if prefix.include?('b')
          prefix.match?(/[ft]/) ? fields(content, raw) : [raw ? content : unescape(content)]
        end
        form = Filling.of(pieces)
        kind == :bytes && form.first == :str ? [:bytes, form.last] : form
      end

      # An f-string as the text it holds and the expressions it fills in.
      def self.fields(content, raw)
        pieces = []
        scanner = StringScanner.new(content)
        until scanner.eos?
          if scanner.skip(/\{\{/n) then pieces << '{'
          elsif scanner.skip(/\}\}/n) then pieces << '}'
          elsif !raw && scanner.scan(/\\N\{[^}]*\}/n) then pieces << scanner.matched
          elsif scanner.skip(/\{/n) then pieces << field(scanner, content)
          else
            text = scanner.scan(/(?:[^{}\\]|\\(?!N\{).|\\\z)+|[\\}]/mn)
            pieces << (raw ? text : unescape(text))
          end
        end
        pieces
      end

      # One field: its expression as it parses, and how it is to be shown.
      def self.field(scanner, content)
        from = scanner.pos
        split = Filled.field(scanner) || (scanner.pos - 1)
        written = content.byteslice(from, split - from)
        shown = content.byteslice(split, scanner.pos - 1 - split)
        [:field, PythonSyntax.expression(written)&.form || written.strip, shown.strip]
      rescue Stopped
        scanner.terminate
        [:field, content.byteslice(from..).strip, '']
      end

      def self.unescape(content)
        return content unless content.include?('\\')

        content.gsub(ESCAPE) { |escape| SIMPLE[escape] || coded(escape) }
      end

      def self.coded(escape)
        number = %w[x u U].include?(escape[1]) ? escape[2..].hex : escape[1..].oct
        [number].pack('U').b
      rescue RangeError
        escape
      end

      # 1_000 is 1000, 0XFF is 255 and 1.50 is 1.5. A whole number and a
      # decimal stay different things.
      def self.number(text)
        digits = text.delete('_').downcase
        digits = digits.chomp('l') unless digits.start_with?('0x') && digits.size < 3
        return [:complex, decimal(digits.chomp('j'))] if digits.end_with?('j') && !digits.start_with?('0x')
        return [:float, decimal(digits)] unless digits.match?(/\A(?:0[xob][0-9a-f]+|[0-9]+)\z/)

        [:int, whole(digits)]
      rescue ArgumentError
        [:num, digits]
      end

      def self.whole(digits)
        Integer(digits)
      rescue ArgumentError
        Integer(digits, 10)
      end

      def self.decimal(digits)
        Float(digits.sub(/\.(?![0-9])/, '.0').sub(/\A\./, '0.'))
      end
      private_class_method :fields, :field, :unescape, :coded, :whole, :decimal
    end

    # Finds where an f-string ends. Since Python 3.12 a field can hold any
    # expression, with strings of its own in the same quotes, so the end is
    # found by reading the fields and not by looking for the next quote.
    module Filled
      TEXT = { ["'", false] => /'|\{|\\.|\n/mn, ['"', false] => /"|\{|\\.|\n/mn,
               ["'", true] => /'''|\{|\\./mn, ['"', true] => /"""|\{|\\./mn }.freeze

      # Moves past the quote that closes the string.
      def self.close(scanner, quote, triple, raw)
        source = scanner.string
        loop do
          scanner.skip_until(TEXT.fetch([quote, triple])) or raise Stopped.new(scanner.pos, 'a string is not closed')
          last = source.getbyte(scanner.pos - 1)
          width = scanner.matched_size
          if last == 123 && width == 1 then (scanner.skip(/\{/n) or field(scanner))
          elsif width == 2 && source.getbyte(scanner.pos - 2) == 92 then named(scanner, raw)
          elsif last == 10 then raise Stopped.new(scanner.pos - 1, 'a string is not closed')
          else return
          end
        end
      end

      # \N{BULLET} names a character. Its braces are not a field.
      def self.named(scanner, raw)
        scanner.skip(/\{[^}'"\n]*\}/n) if !raw && scanner.string.getbyte(scanner.pos - 1) == 78
      end

      # Moves past the } that closes a field. Gives back where the field's
      # expression ends and its conversion or format begins, if it has one.
      def self.field(scanner)
        depth = 0
        loop do
          scanner.skip_until(/['"(\[{)\]}:!]/n) or raise Stopped.new(scanner.pos, 'a string is not closed')
          case scanner.string.getbyte(scanner.pos - 1)
          when 39, 34 then nested(scanner)
          when 40, 91, 123 then depth += 1
          when 41, 93 then depth -= 1
          when 125
            return nil if depth.zero?

            depth -= 1
          when 58 then return format(scanner) if depth.zero?
          else return conversion(scanner) if depth.zero? && scanner.string.getbyte(scanner.pos) != 61
          end
        end
      end

      # A string inside a field, which may be an f-string of its own.
      def self.nested(scanner)
        source = scanner.string
        scanner.pos -= 1
        quote = source.getbyte(scanner.pos) == 34 ? '"' : "'"
        before = source.byteslice([scanner.pos - 2, 0].max, 2).to_s[/[A-Za-z]*\z/]
        Tokens.string(scanner, before, quote)
      end

      def self.conversion(scanner)
        split = scanner.pos - 1
        scanner.skip_until(/[:}]/n) or raise Stopped.new(scanner.pos, 'a string is not closed')
        format(scanner) if scanner.string.getbyte(scanner.pos - 1) == 58
        split
      end

      # How a field is to be shown, which can hold fields of its own.
      def self.format(scanner)
        split = scanner.pos - 1
        loop do
          scanner.skip_until(/[{}]/n) or raise Stopped.new(scanner.pos, 'a string is not closed')
          return split if scanner.string.getbyte(scanner.pos - 1) == 125

          field(scanner)
        end
      end
      private_class_method :named, :nested, :conversion, :format
    end

    # Splits source into tokens: names, numbers, strings and operators, with
    # a token for the end of each logical line and for each step in or out
    # of an indented block. Each token is its kind, its text and where it
    # starts. A keyword's or an operator's kind is itself, as :if or :'('.
    class Tokens
      NAME = /[A-Za-z_\x80-\xff][A-Za-z0-9_\x80-\xff]*/n
      NUMBER = /0[xX][0-9a-fA-F_]+[lL]?|0[oO][0-7_]+[lL]?|0[bB][01_]+[lL]?|
                (?:[0-9][0-9_]*(?:\.[0-9_]*)?|\.[0-9][0-9_]*)(?:[eE][+-]?[0-9][0-9_]*)?[jJlL]?/xn
      OPERATOR = %r{\*\*=?|//=?|>>=?|<<=?|\.\.\.|<>|->|[!=<>+\-*/%&|^@:]=|[-+*/%@&|^<>:.=]}n
      PREFIX = /\A(?:[rRuUbBfFtT]|[bBfFtT][rR]|[rR][bBfFtT]|[uU][rR])\z/
      SPACE = /[ \t\f]+/n
      COMMENT = /#[^\n]*/n
      # What a token is, told from its first byte.
      STARTS = Array.new(256) do |byte|
        case byte
        when 65..90, 95, 97..122, 128..255 then :name
        when 48..57 then :number
        when 46 then :dot
        when 34, 39 then :quote
        when 10 then :line
        when 35 then :comment
        when 92 then :continued
        when 40, 91, 123 then :opener
        when 41, 93, 125 then :closer
        when 44, 59, 126, 96 then :alone
        end
      end.freeze
      # The operators that are one byte and never the start of a longer one.
      SINGLE = '()[]{},;~`'.each_char.to_h { |text| [text.ord, [OPERATORS.fetch(text), text]] }.freeze
      PLAIN = { ["'", false] => /'|\\.|\n/mn, ['"', false] => /"|\\.|\n/mn,
                ["'", true] => /'''|\\./mn, ['"', true] => /"""|\\./mn }.freeze

      attr_reader :kinds, :texts, :starts, :source

      # Source as bytes, with one kind of line ending and no byte order mark.
      def self.clean(source)
        bytes = source.b
        bytes = bytes.byteslice(3..) if bytes.start_with?("\xEF\xBB\xBF".b)
        bytes.include?("\r") ? bytes.gsub(/\r\n?/n, "\n") : bytes
      end

      # Moves past a string that starts at the scanner's place, where its
      # opening quote is.
      def self.string(scanner, prefix, quote)
        triple = !scanner.skip(quote == '"' ? /"""/n : /'''/n).nil?
        scanner.pos += 1 unless triple
        return Filled.close(scanner, quote, triple, prefix.match?(/r/i)) if prefix.match?(/[ft]/i)

        stop = PLAIN.fetch([quote, triple])
        loop do
          scanner.skip_until(stop) or raise Stopped.new(scanner.pos, 'a string is not closed')
          next if scanner.matched_size == 2
          return unless scanner.string.getbyte(scanner.pos - 1) == 10

          raise Stopped.new(scanner.pos - 1, 'a string is not closed')
        end
      end

      def initialize(source)
        @source = Tokens.clean(source)
        @kinds = []
        @texts = []
        @starts = []
        @open = []
        @indents = [0]
        read(StringScanner.new(@source))
      end

      private

      def read(scanner)
        fresh = true
        until scanner.eos?
          fresh = !line_starts(scanner) if fresh
          next if fresh

          scanner.skip(SPACE)
          fresh = token(scanner, scanner.pos)
        end
        finish
      end

      # Takes one token. Says whether a new logical line starts after it.
      def token(scanner, start)
        case STARTS[@source.getbyte(start) || 0]
        when :name then name(scanner, start)
        when :number then add(:num, scanner.scan(NUMBER), start)
        when :dot then STARTS[@source.getbyte(start + 1) || 0] == :number ? add(:num, scanner.scan(NUMBER), start) : operator(scanner, start)
        when :quote then string(scanner, start, '')
        when :line then line_ends(scanner, start)
        when :comment then scanner.skip(COMMENT) && false
        when :continued then (scanner.skip(/\\\n/n) or stop(start, 'unexpected character after a line continuation')) && false
        when :alone then single(scanner, start) && false
        when :opener then opener(scanner, start)
        when :closer then closer(scanner, start)
        else scanner.eos? ? false : operator(scanner, start)
        end
      end

      def single(scanner, start)
        kind, text = SINGLE.fetch(@source.getbyte(start))
        scanner.pos = start + 1
        @kinds << kind
        @texts << text
        @starts << start
        kind
      end

      def opener(scanner, start)
        @open << [single(scanner, start), start]
        false
      end

      def closer(scanner, start)
        kind = single(scanner, start)
        stop(start, "unmatched '#{kind}'") unless OPENERS[@open.pop&.first] == kind
        false
      end

      def name(scanner, start)
        text = scanner.scan(NAME)
        return string(scanner, start, text) if text.bytesize < 3 && STARTS[@source.getbyte(scanner.pos) || 0] == :quote && text.match?(PREFIX)

        @kinds << (KEYWORDS[text] || :name)
        @texts << text
        @starts << start
        false
      end

      def string(scanner, start, prefix)
        Tokens.string(scanner, prefix, @source.getbyte(scanner.pos) == 34 ? '"' : "'")
        add(:str, @source.byteslice(start, scanner.pos - start), start)
      end

      def operator(scanner, start)
        text = scanner.scan(OPERATOR) or stop(start, 'invalid character')
        kind = OPERATORS.fetch(text) { stop(start, 'invalid syntax') }
        @kinds << kind
        @texts << text
        @starts << start
        false
      end

      # The end of a line ends the statement, unless a bracket is open.
      def line_ends(scanner, start)
        scanner.pos += 1
        return false unless @open.empty?

        add(:newline, "\n", start) unless @kinds.empty? || @kinds.last == :newline
        true
      end

      # Reads a line's indentation and steps in or out of blocks to match.
      # A blank line, or one with only a comment, changes nothing. Says
      # whether the line has anything on it.
      def line_starts(scanner)
        width = width_of(scanner.scan(/[ \t\f]*/n))
        scanner.skip(/#[^\n]*/n)
        return false if scanner.skip(/\n/n) || scanner.eos?

        if width > @indents.last
          @indents << width
          add(:indent, '', scanner.pos)
        end
        while width < @indents.last
          @indents.pop
          add(:dedent, '', scanner.pos)
        end
        stop(scanner.pos, 'unindent does not match any outer indentation level') unless width == @indents.last
        true
      end

      # A tab goes to the next multiple of eight, as Python 2 counted it.
      def width_of(space)
        return space.bytesize unless space.include?("\t") || space.include?("\f")

        space.each_byte.reduce(0) do |width, byte|
          if byte == 9 then ((width / 8) + 1) * 8
          elsif byte == 12 then 0
          else width + 1
          end
        end
      end

      def finish
        stop(@open.last.last, "'#{@open.last.first}' was never closed") unless @open.empty?
        add(:newline, "\n", @source.bytesize) unless @kinds.empty? || @kinds.last == :newline
        (@indents.size - 1).times { add(:dedent, '', @source.bytesize) }
        add(:eof, '', @source.bytesize)
      end

      def add(kind, text, start)
        @kinds << kind
        @texts << text
        @starts << start
        false
      end

      def stop(offset, message)
        raise Stopped.new(offset, message)
      end
    end

    # Turns tokens into a tree, one statement at a time.
    class Parser
      COMPOUND = { if: :if_statement, while: :while_statement, for: :for_statement, try: :try_statement,
                   with: :with_statement, def: :definition, class: :class_definition, '@': :decorated }.freeze
      AUGMENTED = %i[+= -= *= /= %= @= &= |= ^= **= //= <<= >>=].to_h { |kind| [kind, true] }.freeze
      # What an expression can start with, besides a name, a number and a string.
      STARTS = %i[( \[ { - + ~ not lambda None True False ... * ` yield].to_h { |kind| [kind, true] }.freeze
      # What follows print when it is Python 2's statement and not a call.
      PRINTED = %i[name num str not lambda None True False { ` ~ \[].to_h { |kind| [kind, true] }.freeze
      AWAITED = %i[name num str ( \[ {].to_h { |kind| [kind, true] }.freeze
      COMPARES = { '<': '<', '>': '>', '==': '==', '>=': '>=', '<=': '<=', '!=': '!=', '<>': '!=',
                   in: 'in', is: 'is', not: 'not in' }.freeze
      BINARY = { '|': 1, '^': 2, '&': 3, '<<': 4, '>>': 4, '+': 5, '-': 5, '*': 6, '/': 6, '//': 6, '%': 6, '@': 6 }.freeze

      def initialize(tokens)
        @kinds = tokens.kinds
        @texts = tokens.texts
        @starts = tokens.starts
        @place = 0
        @pattern = false
      end

      def file
        body = []
        statement(body) until @kinds[@place] == :eof
        Node.new(:module, [body], 0, @place)
      end

      # One expression in brackets and nothing else.
      def alone
        value = atom
        @kinds[@place] == :newline && @kinds[@place + 1] == :eof ? value : stop('invalid syntax')
      end

      private

      def stop(message = 'invalid syntax')
        raise Stopped.new(@starts[@place], message)
      end

      def node(type, parts, first)
        Node.new(type, parts, first, @place - 1)
      end

      def accept(kind)
        return false unless @kinds[@place] == kind

        @place += 1
        true
      end

      def expect(kind)
        accept(kind) or stop(@kinds[@place] == :eof || kind == :indent ? "expected #{kind}" : 'invalid syntax')
      end

      def identifier
        stop unless @kinds[@place] == :name

        @place += 1
        @texts[@place - 1]
      end

      # Tries one reading. If it does not fit, goes back to where it began.
      def attempt
        start = @place
        yield
      rescue Stopped
        @pattern = false
        @place = start
        nil
      end

      def starts_expression?(kind)
        kind == :name || kind == :num || kind == :str || STARTS.key?(kind)
      end

      def statement(body)
        kind = @kinds[@place]
        if (reader = COMPOUND[kind]) then body << send(reader)
        elsif kind == :name && (found = soft_statement) then body << found
        else simple(body)
        end
      end

      # async and match are only keywords where they start a statement of
      # their own, so that older code can still use them as names.
      def soft_statement
        case @texts[@place]
        when 'async' then asynchronous(@place, [])
        when 'match' then attempt { match_statement } if starts_expression?(@kinds[@place + 1])
        end
      end

      def asynchronous(first, decorators)
        case @kinds[@place + 1]
        when :def then (@place += 1) && definition(first, decorators, true)
        when :for then (@place += 1) && for_statement(first, true) if decorators.empty?
        when :with then (@place += 1) && with_statement(first, true) if decorators.empty?
        end
      end

      # The statements on one line, with semicolons between them.
      def simple(body)
        loop do
          body << small
          break unless accept(:';')
          break if @kinds[@place] == :newline
        end
        expect(:newline)
      end

      def small
        first = @place
        kind = @kinds[@place]
        case kind
        when :pass, :break, :continue then (@place += 1) && node(kind, [], first)
        when :return then (@place += 1) && node(:return, [(expressions if starts_expression?(@kinds[@place]))], first)
        when :raise then raise_statement
        when :assert then assert_statement
        when :del then (@place += 1) && node(:del, [expressions], first)
        when :global, :nonlocal then names
        when :import then import
        when :from then from_import
        when :name then soft_small || expression_statement
        else expression_statement
        end
      end

      def assert_statement
        first = @place
        @place += 1
        test = expression
        node(:assert, [test, (expression if accept(:','))], first)
      end

      # raise Declined, raise Declined from error, and Python 2's
      # raise Declined, 'no funds'.
      def raise_statement
        first = @place
        @place += 1
        return node(:raise, [nil, nil], first) unless starts_expression?(@kinds[@place])

        error = expression
        cause = if accept(:from) then expression
                elsif accept(:',') then expressions
                end
        node(:raise, [error, cause], first)
      end

      def names
        first = @place
        kind = @kinds[@place]
        @place += 1
        found = [identifier]
        found << identifier while accept(:',')
        node(kind, [found], first)
      end

      def import
        first = @place
        @place += 1
        found = [aliased(dotted)]
        found << aliased(dotted) while accept(:',')
        node(:import, [found], first)
      end

      def from_import
        first = @place
        @place += 1
        source = +''
        source << @texts[(@place += 1) - 1] while %i[. ...].include?(@kinds[@place])
        source << dotted unless @kinds[@place] == :import
        expect(:import)
        node(:from, [source, imported], first)
      end

      def imported
        return ['*'] if accept(:*)

        wrapped = accept(:'(')
        found = [aliased(identifier)]
        found << aliased(identifier) while accept(:',') && @kinds[@place] == :name
        expect(:')') if wrapped
        found
      end

      def dotted
        text = +identifier
        text << '.' << identifier while accept(:'.')
        text
      end

      def aliased(name)
        accept(:as) ? "#{name} as #{identifier}" : name
      end

      # print, exec and type are names that start a statement of their own
      # only when what follows could not follow a name.
      def soft_small
        first = @place
        following = @kinds[@place + 1]
        case @texts[@place]
        when 'print' then (@place += 1) && node(:print, [expressions], first) if PRINTED.key?(following)
        when 'exec' then (@place += 1) && node(:exec, [expressions], first) if %i[name str].include?(following)
        when 'type' then type_alias(first) if following == :name && %i[= \[].include?(@kinds[@place + 2])
        end
      end

      def type_alias(first)
        @place += 1
        name = identifier
        skip_brackets if @kinds[@place] == :'['
        expect(:'=')
        node(:type, [name, expression], first)
      end

      def expression_statement
        first = @place
        value = expressions
        kind = @kinds[@place]
        if kind == :'=' then assignment(first, value)
        elsif AUGMENTED.key?(kind) then (@place += 1) && node(:augmented, [value, kind, expressions], first)
        elsif kind == :':' then (@place += 1) && annotated(first, value)
        else node(:expr, [value], first)
        end
      end

      def assignment(first, target)
        values = [target]
        values << expressions while accept(:'=')
        value = values.pop
        node(:assign, [values, value], first)
      end

      def annotated(first, target)
        expression
        node(:annotated, [target, (expressions if accept(:'='))], first)
      end

      def block
        expect(:':')
        body = []
        return simple(body) && body unless accept(:newline)

        expect(:indent)
        statement(body) until @kinds[@place] == :dedent
        @place += 1
        body
      end

      def if_statement
        first = @place
        @place += 1
        test = expression
        body = block
        otherwise = if @kinds[@place] == :elif then [if_statement]
                    elsif accept(:else) then block
                    else []
                    end
        node(:if, [test, body, otherwise], first)
      end

      def while_statement
        first = @place
        @place += 1
        test = expression
        node(:while, [test, block, accept(:else) ? block : []], first)
      end

      def for_statement(first = @place, asynchronous = false)
        @place += 1
        target = targets
        expect(:in)
        iterable = expressions
        node(:for, [target, iterable, block, accept(:else) ? block : [], asynchronous], first)
      end

      def try_statement
        first = @place
        @place += 1
        body = block
        handlers = []
        handlers << handler while @kinds[@place] == :except
        otherwise = accept(:else) ? block : []
        final = accept(:finally) ? block : []
        stop('expected except or finally') if handlers.empty? && final.empty?
        node(:try, [body, handlers, otherwise, final], first)
      end

      # except Declined as error, and Python 2's except Declined, error.
      def handler
        first = @place
        @place += 1
        starred = accept(:*)
        type = name = nil
        unless @kinds[@place] == :':'
          type = expression
          if accept(:as) then name = identifier
          elsif accept(:',') then type = node(:tuple, [[type, expressions]], first)
          end
        end
        node(:handler, [type, name, block, starred], first)
      end

      # with open(a) as f, open(b) as g: and, since Python 3.10, the same
      # in brackets, which reads as one tuple until the first as.
      def with_statement(first = @place, asynchronous = false)
        @place += 1
        items = attempt { with_items(false) } || with_items(true)
        node(:with, [items, block, asynchronous], first)
      end

      def with_items(wrapped)
        expect(:'(') if wrapped
        items = [with_item]
        items << with_item while accept(:',') && !(wrapped && @kinds[@place] == :')')
        expect(:')') if wrapped
        stop unless @kinds[@place] == :':'
        items
      end

      def with_item
        first = @place
        value = expression
        node(:item, [value, (target if accept(:as))], first)
      end

      def decorated
        first = @place
        decorators = []
        while accept(:'@')
          decorators << expression
          expect(:newline)
        end
        case @kinds[@place]
        when :def then definition(first, decorators)
        when :class then class_definition(first, decorators)
        else (asynchronous(first, decorators) if @texts[@place] == 'async') || stop
        end
      end

      def definition(first = @place, decorators = [], asynchronous = false)
        @place += 1
        name = identifier
        skip_brackets if @kinds[@place] == :'['
        expect(:'(')
        takes = parameters(:')')
        expect(:')')
        expressions if accept(:'->')
        node(:def, [name, takes, block, decorators, asynchronous], first)
      end

      def class_definition(first = @place, decorators = [])
        @place += 1
        name = identifier
        skip_brackets if @kinds[@place] == :'['
        bases = @kinds[@place] == :'(' ? arguments : []
        node(:class, [name, bases, block, decorators], first)
      end

      # What a function takes. The type beside a parameter is read and left
      # out. Python 2 let a parameter be a tuple, as in def area((w, h)).
      def parameters(closer)
        found = []
        until @kinds[@place] == closer
          first = @place
          kind = @kinds[@place]
          found << case kind
                   when :*, :** then (@place += 1) && node(:param, [kind, (typed(closer) if @kinds[@place] == :name), nil], first)
                   when :/ then (@place += 1) && node(:param, [kind, nil, nil], first)
                   when :'(' then skip_brackets || node(:param, [:tuple, nil, (expression if accept(:'='))], first)
                   else node(:param, [nil, typed(closer), (expression if accept(:'='))], first)
                   end
          break unless accept(:',')
        end
        found
      end

      def typed(closer)
        name = identifier
        star_or_expression if closer == :')' && accept(:':')
        name
      end

      # Steps over brackets and what is in them, as round a function's type
      # parameters.
      def skip_brackets
        depth = 0
        loop do
          kind = @kinds[@place]
          stop if %i[newline eof].include?(kind)
          depth += 1 if OPENERS.key?(kind)
          depth -= 1 if CLOSERS.key?(kind)
          @place += 1
          return nil if depth.zero?
        end
      end

      # match and case, where a pattern is read as an expression that may
      # also say as name.
      def match_statement
        first = @place
        @place += 1
        subject = expressions
        expect(:':')
        expect(:newline)
        expect(:indent)
        cases = []
        cases << case_block until @kinds[@place] == :dedent
        @place += 1
        node(:match, [subject, cases], first)
      end

      def case_block
        first = @place
        stop unless @kinds[@place] == :name && @texts[@place] == 'case'
        @place += 1
        @pattern = true
        pattern = expressions
        @pattern = false
        guard = (expression if accept(:if))
        node(:case, [pattern, guard, block], first)
      end

      # One expression, or several with commas between them, which is a tuple.
      def expressions
        first = @place
        value = star_or_expression
        return value unless @kinds[@place] == :','

        items = [value]
        items << star_or_expression while accept(:',') && starts_expression?(@kinds[@place])
        node(:tuple, [items], first)
      end

      def star_or_expression
        return expression unless @kinds[@place] == :*

        first = @place
        @place += 1
        node(:star, [binary(0)], first)
      end

      # What a for loop or a with statement gives names to.
      def targets
        first = @place
        value = target
        return value unless @kinds[@place] == :','

        items = [value]
        items << target while accept(:',') && starts_expression?(@kinds[@place])
        node(:tuple, [items], first)
      end

      def target
        return binary(0) unless @kinds[@place] == :*

        first = @place
        @place += 1
        node(:star, [binary(0)], first)
      end

      def expression
        return lambda_expression if @kinds[@place] == :lambda

        first = @place
        value = or_test
        case @kinds[@place]
        when :if then @pattern ? value : conditional(first, value)
        when :':=' then (@place += 1) && node(:walrus, [value, expression], first)
        when :as then @pattern ? (@place += 1) && node(:as, [value, identifier], first) : value
        else value
        end
      end

      def conditional(first, value)
        @place += 1
        test = or_test
        expect(:else)
        node(:ifexp, [test, value, expression], first)
      end

      def lambda_expression
        first = @place
        @place += 1
        takes = parameters(:':')
        expect(:':')
        node(:lambda, [takes, expression], first)
      end

      def or_test
        first = @place
        value = and_test
        value = node(:or, [value, and_test], first) while accept(:or)
        value
      end

      def and_test
        first = @place
        value = not_test
        value = node(:and, [value, not_test], first) while accept(:and)
        value
      end

      def not_test
        return comparison unless @kinds[@place] == :not

        first = @place
        @place += 1
        node(:not, [not_test], first)
      end

      # A chain of comparisons, as in 0 < total <= limit, is one node.
      def comparison
        first = @place
        value = binary(0)
        return value unless COMPARES.key?(@kinds[@place])

        operators = []
        values = []
        while (operator = comparing)
          operators << operator
          values << binary(0)
        end
        operators.empty? ? value : node(:compare, [value, operators, values], first)
      end

      def comparing
        kind = @kinds[@place]
        operator = COMPARES[kind] or return
        if kind == :not
          return unless @kinds[@place + 1] == :in

          @place += 1
        elsif kind == :is && @kinds[@place + 1] == :not
          @place += 1
          operator = 'is not'
        end
        @place += 1
        operator
      end

      def binary(above)
        first = @place
        left = unary
        while (binds = BINARY[@kinds[@place]]) && binds > above
          operator = @kinds[@place]
          @place += 1
          left = node(:binary, [operator, left, binary(binds)], first)
        end
        left
      end

      def unary
        kind = @kinds[@place]
        return power unless %i[- + ~].include?(kind)

        first = @place
        @place += 1
        node(:unary, [kind, unary], first)
      end

      def power
        first = @place
        value = if @kinds[@place] == :name && AWAITED.key?(@kinds[@place + 1]) && @texts[@place] == 'await'
                  (@place += 1) && node(:await, [primary], first)
                else primary
                end
        return value unless accept(:**)

        node(:binary, [:**, value, unary], first)
      end

      # A name or a literal, and what is done to it: called, subscripted,
      # or asked for an attribute.
      def primary
        first = @place
        value = atom
        loop do
          case @kinds[@place]
          when :'(' then value = node(:call, [value, arguments], first)
          when :'[' then value = subscript(first, value)
          when :'.' then value = attribute(first, value)
          else return value
          end
        end
      end

      def attribute(first, value)
        @place += 1
        stop unless @texts[@place].match?(/\A[A-Za-z_\x80-\xff]/n)

        @place += 1
        node(:attr, [value, @texts[@place - 1]], first)
      end

      def subscript(first, value)
        @place += 1
        start = @place
        index = slice
        if @kinds[@place] == :','
          items = [index]
          items << slice while accept(:',') && @kinds[@place] != :']'
          index = node(:tuple, [items], start)
        end
        expect(:']')
        node(:subscript, [value, index], first)
      end

      def slice
        first = @place
        from = (star_or_expression unless @kinds[@place] == :':')
        return from unless accept(:':')

        to = (expression unless %i[: \] ,].include?(@kinds[@place]))
        step = (expression if accept(:':') && !%i[\] ,].include?(@kinds[@place]))
        node(:slice, [from, to, step], first)
      end

      def arguments
        @place += 1
        found = []
        until @kinds[@place] == :')'
          found << argument
          break unless accept(:',')
        end
        expect(:')')
        found
      end

      def argument
        first = @place
        kind = @kinds[@place]
        if %i[* **].include?(kind) then (@place += 1) && node(kind == :* ? :star : :double_star, [expression], first)
        elsif kind == :name && @kinds[@place + 1] == :'=' then (@place += 2) && node(:keyword, [@texts[first], expression], first)
        else
          value = expression
          comprehension? ? node(:generator, [value, clauses], first) : value
        end
      end

      def atom
        first = @place
        kind = @kinds[@place]
        case kind
        when :name, :num then (@place += 1) && Node.new(kind, [@texts[first]], first, first)
        when :str
          @place += 1
          @place += 1 while @kinds[@place] == :str
          Node.new(:str, @texts[first...@place], first, @place - 1)
        when :None, :True, :False then (@place += 1) && Node.new(:const, [kind], first, first)
        when :'(' then group
        when :'[' then list
        when :'{' then braces
        when :'...' then (@place += 1) && node(:ellipsis, [], first)
        when :'`' then backticks
        when :yield then yielded
        when :lambda then lambda_expression
        else stop
        end
      end

      # Python 2's `total`, for repr(total).
      def backticks
        first = @place
        @place += 1
        value = expressions
        expect(:'`')
        node(:repr, [value], first)
      end

      def yielded
        first = @place
        @place += 1
        return node(:yield_from, [expression], first) if accept(:from)

        node(:yield, [(expressions if starts_expression?(@kinds[@place]))], first)
      end

      def comprehension?
        kind = @kinds[@place]
        kind == :for || (kind == :name && @kinds[@place + 1] == :for && @texts[@place] == 'async')
      end

      def clauses
        found = []
        while comprehension?
          first = @place
          asynchronous = @kinds[@place] == :name
          @place += asynchronous ? 2 : 1
          over = targets
          expect(:in)
          iterable = or_test
          conditions = []
          conditions << or_test while accept(:if)
          found << node(:clause, [over, iterable, conditions, asynchronous], first)
        end
        found
      end

      # Brackets round one expression are left out of the tree. Round
      # several, or none, they make a tuple.
      def group
        first = @place
        @place += 1
        return (@place += 1) && node(:tuple, [[]], first) if @kinds[@place] == :')'

        value = star_or_expression
        if comprehension? then closed(:generator, [value, clauses], first, :')')
        elsif @kinds[@place] == :',' then closed(:tuple, [rest_of(value, :')')], first, :')')
        else expect(:')') && value
        end
      end

      def list
        first = @place
        @place += 1
        return (@place += 1) && node(:list, [[]], first) if @kinds[@place] == :']'

        value = star_or_expression
        return closed(:list_made, [value, clauses], first, :']') if comprehension?

        closed(:list, [rest_of(value, :']')], first, :']')
      end

      def braces
        first = @place
        @place += 1
        return (@place += 1) && node(:dict, [[]], first) if @kinds[@place] == :'}'
        return dict(first, nil) if @kinds[@place] == :**

        key = star_or_expression
        if @kinds[@place] == :':' then dict(first, key)
        elsif comprehension? then closed(:set_made, [key, clauses], first, :'}')
        else closed(:set, [rest_of(key, :'}')], first, :'}')
        end
      end

      def dict(first, key)
        pairs = []
        loop do
          if key.nil? && accept(:**) then pairs << [nil, binary(0)]
          else
            key ||= expression
            expect(:':')
            value = expression
            return closed(:dict_made, [key, value, clauses], first, :'}') if pairs.empty? && comprehension?

            pairs << [key, value]
          end
          key = nil
          break unless accept(:',') && @kinds[@place] != :'}'
        end
        closed(:dict, [pairs], first, :'}')
      end

      def rest_of(value, closer)
        items = [value]
        items << star_or_expression while accept(:',') && @kinds[@place] != closer
        items
      end

      def closed(type, parts, first, closer)
        expect(closer)
        node(type, parts, first)
      end
    end
  end
end

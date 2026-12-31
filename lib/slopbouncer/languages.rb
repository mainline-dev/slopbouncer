# frozen_string_literal: true

require_relative 'ruby_tests'
require_relative 'python_tests'

module Slopbouncer
  # The languages Slopbouncer reads tests in. Each says which files are its
  # tests, which other files sit among its tests, and what reads them.
  module Languages
    # Minitest and RSpec.
    module Ruby
      TEST_FILE = %r{(\A|/)(test|spec)/.*\.rb\z|(\A|/)(test_[^/]*|[^/]*_(test|spec))\.rb\z}
      TEST_DIRECTORY = %r{(\A|/)(test|spec)/}

      def self.tests
        RubyTests
      end

      def self.test_file?(path)
        path.match?(TEST_FILE)
      end

      # A file that tests may call into: a test file, or one beside them.
      def self.among_tests?(path)
        path.end_with?('.rb') && (path.match?(TEST_FILE) || path.match?(TEST_DIRECTORY))
      end

      # The groups of assertion names a project declares equivalent, as the
      # reader names assertions.
      def self.equivalents(groups)
        groups
      end
    end

    # pytest and unittest.
    module Python
      TEST_FILE = %r{(\A|/)tests?/.*\.py\z|(\A|/)(test_[^/]*|[^/]*_tests?|tests?)\.py\z}

      def self.tests
        PythonTests
      end

      def self.test_file?(path)
        path.match?(TEST_FILE)
      end

      def self.among_tests?(path)
        test_file?(path)
      end

      def self.equivalents(groups)
        groups.map { |group| Array(group).map { |name| PythonTests.named(name.to_s) } }
      end
    end

    ALL = [Ruby, Python].freeze

    # The language a path is a test file of, if it is one.
    def self.of(path)
      ALL.find { |language| language.test_file?(path) }
    end

    # The language a path sits among the tests of, if it does.
    def self.among_tests(path)
      ALL.find { |language| language.among_tests?(path) }
    end
  end
end

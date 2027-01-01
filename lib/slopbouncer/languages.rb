# frozen_string_literal: true

require_relative 'git'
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

      # Every Ruby test file is taken to hold tests.
      def self.named_for_tests?(_path)
        true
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

      # The test files that could hold a test calling one of these names:
      # those with the name somewhere in them, which git can say without
      # any being read. A method called in a way that does not spell its
      # name out, as total= is in basket.total = 5 and [] is in basket[0],
      # could be called from any of them.
      def self.test_files_naming(names, revision)
        spelled = names.map { |name| name.delete_suffix('=') }
        return Git.files(revision).select { |file| test_file?(file) } unless spelled.all? { |name| name.match?(/\A\w+[?!]?\z/) }

        Git.naming(spelled, revision, '*.rb', whole: false).select { |file| test_file?(file) }
      end

      # What these files hold, asked of git in one go and read as git's
      # output is read one file at a time.
      def self.held(files, revision)
        return {} unless revision

        Git.show_all(revision, files).transform_values { |source| source.force_encoding(Encoding.default_external) }
      end
    end

    # pytest and unittest.
    module Python
      # Named as pytest and unittest look for tests: test_basket.py,
      # basket_test.py, and Django's tests.py.
      NAMED = %r{(\A|/)(test_[^/]*|[^/]*_tests?|tests?)\.py\z}
      # Beside the tests, where older projects keep tests under any name.
      AMONG = %r{(\A|/)tests?/.*\.py\z}
      # pytest's own file of fixtures, which it never collects tests from.
      FIXTURES = %r{(\A|/)conftest\.py\z}

      def self.tests
        PythonTests
      end

      def self.test_file?(path)
        (path.match?(NAMED) || path.match?(AMONG)) && !path.match?(FIXTURES)
      end

      # Whether the file's name says it holds tests. A file that is only
      # beside the tests may be data for them, and may not be Python that
      # parses at all.
      def self.named_for_tests?(path)
        path.match?(NAMED)
      end

      # A file that tests may call into or take fixtures from.
      def self.among_tests?(path)
        test_file?(path) || path.match?(FIXTURES)
      end

      # The test files that mention one of these names. A Python project can
      # hold thousands of test files, so git is asked which ones to read.
      def self.test_files_naming(names, revision)
        Git.naming(names, revision, '*.py').select { |file| test_file?(file) }
      end

      # What these files hold, asked of git in one go. There can be hundreds.
      def self.held(files, revision)
        revision ? Git.show_all(revision, files) : {}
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

# frozen_string_literal: true

module Slopbouncer
  # The "Test changes:" section of a commit message, where whoever commits
  # says why each test the commit weakens had to change, a line for each:
  #
  #   Test changes:
  #   - test/basket_test.rb: Basket adds up: size moved to its own test
  #
  # A line naming only a file explains every test deleted from it, and
  # nothing else, so a test file deleted whole needs one line:
  #
  #   - test/till_test.rb: the till is its own gem now
  #
  # The commit hook reads the message being committed, and a range reads the
  # messages of every commit in it. Either way a finding is explained by a
  # line that names it and gives a reason.
  module ChangeReasons
    SECTION = 'Test changes:'

    # The reason given for each finding, in the same order, or nil for a
    # finding no message explains.
    def self.reasons(messages, findings)
      lines = messages.flat_map { |message| section(message) }
      findings.map { |finding| for_the_test(lines, finding) || for_the_file(lines, finding, findings) }
    end

    # The lines to add to a message to explain the findings, each with the
    # reason offered for it, if there is one. A test gets one line however
    # many of its checks are weakened, since one line explains them all. A
    # file whose findings are all deleted tests gets one line, with a reason
    # when they share one.
    def self.lines(findings, offered)
      findings.zip(offered).group_by { |finding, _reason| finding.file }.flat_map do |file, found|
        next "- #{file}: #{found.map(&:last).uniq.one? ? found.first.last : ''}" if found.all? { |finding, _reason| finding.rule == 'test_deleted' }

        found.group_by { |finding, _reason| finding.test }.map do |test, about|
          "- #{file}: #{test}: #{about.map(&:last).compact.first}"
        end
      end
    end

    def self.for_the_test(lines, finding)
      said(lines, "- #{finding.file}: #{finding.test}:").first
    end

    # A line that names the file and then no test reported in it.
    def self.for_the_file(lines, finding, findings)
      return unless finding.rule == 'test_deleted'

      named = findings.select { |other| other.file == finding.file }.map { |other| "#{other.test}:" }
      said(lines, "- #{finding.file}:").find { |reason| named.none? { |test| reason.start_with?(test) } }
    end

    # The reasons in the lines that start so, those with one.
    def self.said(lines, start)
      lines.filter_map { |line| line.delete_prefix(start).strip if line.start_with?(start) }.reject(&:empty?)
    end

    # The section's lines. Lines git would strip as comments are not read.
    def self.section(message)
      lines = message.lines.map(&:rstrip).reject { |line| line.start_with?('#') }
      after = lines.drop_while { |line| line.strip != SECTION }.drop(1)
      after.take_while { |line| line.start_with?('- ') }
    end
    private_class_method :for_the_test, :for_the_file, :said, :section
  end
end

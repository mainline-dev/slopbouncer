# frozen_string_literal: true

require_relative 'commit_log'
require_relative 'commit_memory'

module Slopbouncer
  # Run as git's commit-msg hook. It reads the tests the commit changes, as
  # staged, and stops a commit that weakens one until the message says why,
  # in a "Test changes:" section with a line for each such test:
  #
  #   Test changes:
  #   - test/basket_test.rb: Basket adds up: size moved to its own test
  #
  # What a message has explained is remembered, so the same change committed
  # again goes through quietly. When it cannot check a commit at all, it says
  # so and lets the commit through: a broken setup never stops anyone.
  module CommitHook
    SECTION = 'Test changes:'

    def self.call(message_path)
      message = File.read(message_path)
      findings = Slopbouncer.check_staged
      remembered, unknown = findings.partition { |finding| CommitMemory.known?(finding) }
      explained, unexplained = unknown.partition { |finding| explains?(message, finding) }
      CommitMemory.remember(explained)
      CommitLog.record('checked' => true, 'findings' => findings.size, 'explained_in_message' => explained.size,
        'already_explained' => remembered.size, 'stopped' => unexplained.any?)
      return 0 if unexplained.empty?

      warn stopped(unexplained)
      1
    rescue StandardError => e
      warn "Slopbouncer could not run: #{e.message}. This commit was not checked."
      CommitLog.record('checked' => false)
      0
    end

    # Whether the message's "Test changes:" section names the finding's file
    # and test, with a reason after them. Lines git would strip as comments
    # are not read.
    def self.explains?(message, finding)
      start = "- #{finding.file}: #{finding.test}:"
      section(message).any? { |line| line.start_with?(start) && !line.delete_prefix(start).strip.empty? }
    end

    def self.section(message)
      lines = message.lines.map(&:rstrip).reject { |line| line.start_with?('#') }
      after = lines.drop_while { |line| line.strip != SECTION }.drop(1)
      after.take_while { |line| line.start_with?('- ') }
    end

    # An assertion swapped for another kind is reported as removed, so a
    # commit stopped for one is told how to say the two make the same check.
    def self.stopped(findings)
      declare = "\nIf these make the same check, declare them under equivalents in #{CONFIG}.\n" if findings.any?(&:swapped)
      <<~MESSAGE
        Slopbouncer: this commit looks to weaken #{findings.size} existing #{findings.size == 1 ? 'test' : 'tests'}.

        #{Slopbouncer.report(findings)}
        #{declare}
        Put each test back, or add this to the commit message, with a reason on each line:

        #{SECTION}
        #{findings.map { |finding| "- #{finding.file}: #{finding.test}: " }.join("\n")}
      MESSAGE
    end
    private_class_method :explains?, :section, :stopped
  end
end

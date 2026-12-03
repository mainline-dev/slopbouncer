# frozen_string_literal: true

require_relative 'commit_log'
require_relative 'commit_memory'
require_relative 'change_reasons'

module Slopbouncer
  # Run as git's commit-msg hook. It reads the tests the commit changes, as
  # staged, and stops a commit that weakens one until the message says why,
  # in a "Test changes:" section (see ChangeReasons).
  #
  # The reason has to be in the commit that lands. The reasons in a commit
  # that went through are remembered, so when the same change is stopped
  # again, after a reset or an amend, its lines come filled in, ready to
  # paste. When it cannot check a commit at all, it says so and lets the
  # commit through: a broken setup never stops anyone.
  module CommitHook
    def self.call(message_path)
      findings = Slopbouncer.check_staged
      reasons = ChangeReasons.reasons([File.read(message_path)], findings)
      unexplained = findings.zip(reasons).filter_map { |finding, reason| finding unless reason }
      offered = unexplained.map { |finding| CommitMemory.reason(finding) }
      CommitLog.record('checked' => true, 'findings' => findings.size, 'explained_in_message' => reasons.compact.size,
        'reason_offered_from_memory' => offered.compact.size, 'stopped' => unexplained.any?)
      if unexplained.empty?
        CommitMemory.remember(findings.zip(reasons))
        return 0
      end

      warn stopped(unexplained, offered)
      1
    rescue StandardError => e
      warn "Slopbouncer could not run: #{e.message}. This commit was not checked."
      CommitLog.record('checked' => false)
      0
    end

    # An assertion swapped for another kind is reported as removed, so a
    # commit stopped for one is told how to say the two make the same check.
    # Each line comes with the reason remembered for it, when there is one.
    def self.stopped(findings, offered)
      declare = "\nIf these make the same check, declare them under equivalents in #{CONFIG}.\n" if findings.any?(&:swapped)
      <<~MESSAGE
        Slopbouncer: this commit looks to weaken #{findings.size} existing #{findings.size == 1 ? 'test' : 'tests'}.

        #{Slopbouncer.report(findings)}
        #{declare}
        Put each test back, or add this to the commit message, with a reason on each line:

        #{ChangeReasons::SECTION}
        #{ChangeReasons.lines(findings, offered).join("\n")}
      MESSAGE
    end
    private_class_method :stopped
  end
end

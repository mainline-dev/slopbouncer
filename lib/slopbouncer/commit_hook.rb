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
      found = Slopbouncer.check_staged
      explained = found.zip(ChangeReasons.reasons([File.read(message_path)], found))
      stops, notes = explained.partition { |finding, _reason| Trip.stop?(finding) }
      findings = stops.map(&:first)
      reasons = stops.map(&:last)
      notes = notes.map(&:first)
      unexplained = stops.filter_map { |finding, reason| finding unless reason }
      offered = unexplained.map { |finding| CommitMemory.reason(finding) }
      CommitLog.record('checked' => true, 'findings' => findings.size, 'notes' => notes.size, 'explained_in_message' => reasons.compact.size,
        'reason_offered_from_memory' => offered.compact.size, 'stopped' => unexplained.any?)
      return passed(stops, notes) if unexplained.empty?

      warn stopped(unexplained, offered, notes)
      1
    rescue StandardError => e
      warn "Slopbouncer could not run: #{e.message}. This commit was not checked."
      CommitLog.record('checked' => false)
      0
    end

    # A commit that nothing stops goes through. What it only changes about
    # its tests is said, briefly, and asks for nothing.
    def self.passed(stops, notes)
      CommitMemory.remember(stops)
      warn "Slopbouncer:#{Slopbouncer.noted(notes, 'This does not stop the commit, and needs no reason')}" if notes.any?
      0
    end

    # An assertion swapped for another kind is reported as removed, so a
    # commit stopped for one is told how to say the two make the same check.
    # Each line comes with the reason remembered for it, when there is one.
    def self.stopped(findings, offered, notes)
      declare = "\nIf these make the same check, declare them under equivalents in #{CONFIG}.\n" if findings.any?(&:swapped)
      <<~MESSAGE
        Slopbouncer: this commit looks to weaken #{findings.size} existing #{findings.size == 1 ? 'test' : 'tests'}.

        #{Slopbouncer.report(findings)}
        #{declare}
        Put each test back, or add this to the commit message, with a reason on each line:

        #{ChangeReasons::SECTION}
        #{ChangeReasons.lines(findings, offered).join("\n")}
        #{Slopbouncer.noted(notes, 'These do not stop the commit, and need no reason')}
      MESSAGE
    end
    private_class_method :passed, :stopped
  end
end

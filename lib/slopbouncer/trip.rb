# frozen_string_literal: true

module Slopbouncer
  # Slopbouncer is a tripwire: it stops a change only for a test that checks
  # less, or that it could not check. A finding is a stop or a note by its
  # rule. A stop has to be answered, with a reason in the commit message or
  # by an agent before it finishes. A note is shown and asks for nothing.
  #
  # A project can move a rule from one side to the other in its settings:
  #   stops: rules that stop as well, such as expected_value_changed.
  #   notes: rules that only note, such as skip_added.
  module Trip
    # A test checks less, or the check itself was not made.
    STOPS = %w[assertion_removed test_deleted skip_added no_assertions unreadable equivalents_changed stops_changed].freeze
    # A test checks something different.
    NOTES = %w[expected_value_changed subject_changed assertion_changed helper_changed].freeze
    # Changes to what Slopbouncer will flag or stop for. No setting makes
    # one of these a note, or it could be used to quiet the rest unseen.
    ALWAYS = %w[equivalents_changed stops_changed].freeze

    # The rules that stop, as a project's settings have them.
    def self.stops(settings)
      said = ->(key) { Array(settings[key]).map(&:to_s) & (STOPS + NOTES) }
      (STOPS + said.call('stops') - (said.call('notes') - ALWAYS)).uniq
    end

    # Says of each finding whether it stops.
    def self.mark(findings, settings)
      stops = stops(settings)
      findings.each { |finding| finding.kind = stops.include?(finding.rule) ? 'stop' : 'note' }
    end

    def self.stop?(finding)
      finding.kind != 'note'
    end

    # What a change to the settings changes about what stops: the rules
    # that stop now and did not, and those that did and no longer do.
    def self.changed(was, now)
      before = stops(was)
      after = stops(now)
      said = []
      said << "now stops for #{(after - before).sort.join(', ')}" if (after - before).any?
      said << "no longer stops for #{(before - after).sort.join(', ')}" if (before - after).any?
      said.join('; ') unless said.empty?
    end
  end
end

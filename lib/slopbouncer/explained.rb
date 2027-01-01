# frozen_string_literal: true

require 'json'
require_relative 'git'

module Slopbouncer
  # What a coding agent's hook has already shown the agent for the work in
  # hand, so that it is sent back only for what is new. It is kept under the
  # git directory, out of the working tree, and belongs to one HEAD: once
  # HEAD moves the work in hand is new, and nothing of it has been shown.
  module Explained
    FILE = 'slopbouncer-explained.json'

    # Findings that are shown every time, however often they have been. A
    # change to what a project declares equivalent quiets Slopbouncer, so
    # nothing may quiet that change in turn.
    ALWAYS = %w[equivalents_changed stops_changed].freeze

    # The findings the agent has not been shown yet. All of them count as
    # shown from now on, and any that have gone are forgotten, so a finding
    # put right and then brought back is shown again.
    def self.unseen(findings)
      shown = recall
      remember(findings.map { |finding| fingerprint(finding) })
      findings.reject { |finding| !ALWAYS.include?(finding.rule) && shown.include?(fingerprint(finding)) }
    end

    # A finding is the same finding when its file, test, rule and what it says
    # changed are the same.
    def self.fingerprint(finding)
      JSON.generate([finding.file, finding.test, finding.rule, finding.before || finding.detail, finding.after])
    end

    def self.recall
      kept = JSON.parse(File.read(path))
      kept['head'] == Git.head ? kept['shown'].to_a : []
    rescue Errno::ENOENT, JSON::ParserError
      []
    end

    # Where it cannot be written, nothing is remembered and every finding is
    # shown each time, as before there was a memory.
    def self.remember(fingerprints)
      File.write(path, JSON.generate('head' => Git.head, 'shown' => fingerprints))
    rescue SystemCallError
      nil
    end

    def self.path
      File.join(Git.directory, FILE)
    end
    private_class_method :fingerprint, :recall, :remember, :path
  end
end

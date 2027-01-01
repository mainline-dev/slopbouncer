# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require_relative 'git'

module Slopbouncer
  # The reasons given in commits that went through, each kept with the finding
  # it explained, so the same change stopped again, after a reset or an amend,
  # is offered its reason ready to paste. A reason is only offered: the commit
  # that lands has to give it. It is kept in the git directory, out of the
  # working tree, and lasts across commits. A change to the assertions
  # declared equivalent quiets Slopbouncer, so no reason is offered for one.
  module CommitMemory
    FILE = 'explained.json'
    NEVER_OFFERED = %w[equivalents_changed stops_changed].freeze

    # The reason remembered for the finding, if there is one to offer.
    def self.reason(finding)
      recall[fingerprint(finding)] unless NEVER_OFFERED.include?(finding.rule)
    end

    # Findings, each with the reason a commit that went through gave it.
    def self.remember(explained)
      return if explained.empty?

      reasons = recall.merge(explained.to_h { |finding, reason| [fingerprint(finding), reason] })
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, JSON.generate('reasons' => reasons))
    end

    # The same finding: the same file, test and kind, changing the same thing
    # into the same thing, however it was spaced.
    def self.fingerprint(finding)
      said = [finding.file, finding.test, finding.rule, finding.before || finding.detail, finding.after]
      Digest::SHA256.hexdigest(JSON.generate(said.map { |part| part.to_s.gsub(/\s+/, ' ').strip }))
    end

    # Reasons by fingerprint. A file from before 0.6.0 kept no reasons, so it
    # has none to offer.
    def self.recall
      reasons = JSON.parse(File.read(path))['reasons']
      reasons.is_a?(Hash) ? reasons : {}
    rescue Errno::ENOENT, JSON::ParserError
      {}
    end

    def self.path
      File.join(Git.directory, 'slopbouncer', FILE)
    end
    private_class_method :fingerprint, :recall, :path
  end
end

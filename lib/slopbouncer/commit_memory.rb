# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require_relative 'git'

module Slopbouncer
  # The findings a commit message has explained, so the same change committed
  # again, after a reset or an amend, goes through quietly. It is kept in the
  # git directory, out of the working tree, and lasts across commits. A
  # change to the assertions declared equivalent quiets Slopbouncer, so
  # nothing quiets that change in turn.
  module CommitMemory
    FILE = 'explained.json'
    ALWAYS = %w[equivalents_changed].freeze

    def self.known?(finding)
      !ALWAYS.include?(finding.rule) && recall.include?(fingerprint(finding))
    end

    def self.remember(findings)
      return if findings.empty?

      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, JSON.generate('fingerprints' => (recall + findings.map { |finding| fingerprint(finding) }).uniq))
    end

    # The same finding: the same file, test and kind, changing the same thing
    # into the same thing, however it was spaced.
    def self.fingerprint(finding)
      said = [finding.file, finding.test, finding.rule, finding.before || finding.detail, finding.after]
      Digest::SHA256.hexdigest(JSON.generate(said.map { |part| part.to_s.gsub(/\s+/, ' ').strip }))
    end

    def self.recall
      JSON.parse(File.read(path)).fetch('fingerprints', [])
    rescue Errno::ENOENT, JSON::ParserError
      []
    end

    def self.path
      File.join(Git.directory, 'slopbouncer', FILE)
    end
    private_class_method :fingerprint, :recall, :path
  end
end

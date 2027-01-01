# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'time'
require_relative 'git'

module Slopbouncer
  # One line for each commit the hook ran on, in the git directory, so that
  # `slopbouncer stats` can say how often it stopped one and why the others
  # went through.
  module CommitLog
    FILE = 'log.jsonl'
    COUNTS = %w[checked stopped findings notes explained_in_message reason_offered_from_memory not_checked].freeze

    def self.record(entry)
      FileUtils.mkdir_p(File.dirname(path))
      File.open(path, 'a') { |file| file.puts(JSON.generate({ 'at' => Time.now.utc.iso8601 }.merge(entry))) }
    rescue SystemCallError
      nil
    end

    def self.totals
      entries = File.readlines(path).filter_map { |line| entry(line) }
      checked = entries.select { |entry| entry['checked'] }
      { 'checked' => checked.size, 'stopped' => checked.count { |entry| entry['stopped'] },
        'findings' => checked.sum { |entry| entry['findings'].to_i },
        'notes' => checked.sum { |entry| entry['notes'].to_i },
        'explained_in_message' => checked.sum { |entry| entry['explained_in_message'].to_i },
        'reason_offered_from_memory' => checked.sum { |entry| entry['reason_offered_from_memory'].to_i },
        'not_checked' => entries.count { |entry| !entry['checked'] } }
    rescue Errno::ENOENT
      COUNTS.to_h { |count| [count, 0] }
    end

    def self.entry(line)
      JSON.parse(line)
    rescue JSON::ParserError
      nil
    end

    def self.path
      File.join(Git.directory, 'slopbouncer', FILE)
    end
    private_class_method :entry, :path
  end
end

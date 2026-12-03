# frozen_string_literal: true

require 'fileutils'
require 'json'

module Slopbouncer
  # Sets Slopbouncer up in the current repository: as git's commit-msg hook,
  # which every commit runs whoever makes it, or as a coding agent's turn-end
  # hook. Everything already there is kept, and setting up twice changes
  # nothing.
  module Install
    # The line the commit hook runs. Without the slopbouncer command it says
    # the commit was not checked and lets it through.
    LINE = 'command -v slopbouncer >/dev/null 2>&1 && { slopbouncer commit-msg "$1" || exit 1; } || ' \
           'echo "Slopbouncer could not run: the slopbouncer command was not found. This commit was not checked." >&2'
    # The shells whose hooks Slopbouncer adds its line to.
    SHELLS = %w[sh bash zsh dash].freeze
    # What Claude Code may not run, since --no-verify skips every hook and
    # core.hooksPath can point git at no hooks: --no-verify or -n straight
    # after git commit or later in it, and any git command naming
    # core.hooksPath. A Bash rule matches the command as written, so another
    # spelling, such as git -C . commit -n or -an, gets past them.
    DENY = ['Bash(git commit --no-verify:*)', 'Bash(git commit -n:*)', 'Bash(git commit * --no-verify*)',
            'Bash(git commit * -n*)', 'Bash(git *core.hooksPath*)'].freeze

    # Sets up the commit hook, and for Claude Code the rules that deny it
    # --no-verify. Says what it did, a line for each.
    def self.commit_hook(agent_name = nil, local: false)
      agent = Agents.named(agent_name) if agent_name
      done = [hook]
      done << deny(agent.settings_path(local: local)) if agent == Agents::ClaudeCode
      done.join("\n")
    end

    # Writes the commit-msg hook wherever git runs hooks from. A shell hook the
    # project already has gets one line, after its first, so it runs before
    # anything that might end the hook early. A hook in any other language is
    # left as it is, with the line to add by hand.
    def self.hook
      path = Git.hook_path('commit-msg')
      where = File.dirname(path)
      return "The commit-msg hook in #{where} already runs Slopbouncer. Nothing changed." if File.exist?(path) && File.read(path).include?('slopbouncer commit-msg')

      FileUtils.mkdir_p(where)
      if File.exist?(path)
        lines = File.read(path).lines
        raise Error, by_hand(path) unless shell?(lines.first.to_s)

        File.write(path, lines.insert(1, "#{LINE}\n").join)
        File.chmod(File.stat(path).mode | 0o111, path)
        return "Added Slopbouncer to the commit-msg hook in #{where}. Both run on every commit."
      end

      File.write(path, "#!/bin/sh\n#{LINE}\n")
      File.chmod(0o755, path)
      "Set up the commit-msg hook in #{where}. Every commit that weakens a test now needs a reason."
    end

    # Whether a hook's first line runs it with a shell the line can go in:
    # #!/bin/sh, #!/bin/bash -e or #!/usr/bin/env zsh, say.
    def self.shell?(first)
      return false unless first.start_with?('#!')

      words = first.delete_prefix('#!').split
      words = words.drop(1).reject { |word| word.start_with?('-') } if File.basename(words.first.to_s) == 'env'
      SHELLS.include?(File.basename(words.first.to_s))
    end

    def self.by_hand(path)
      "#{path} is not a shell script, so Slopbouncer cannot add itself to it. Nothing changed. " \
        "To have it check commits, make the hook run this shell line, with the message file as its argument:\n\n#{LINE}"
    end

    def self.deny(path)
      settings = read(path)
      denied = Array(settings.dig('permissions', 'deny'))
      missing = DENY - denied
      return "#{path} already denies git commit --no-verify. Nothing changed." if missing.empty?

      settings['permissions'] = (settings['permissions'] || {}).merge('deny' => denied + missing)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "#{JSON.pretty_generate(settings)}\n")
      "Added rules to #{path} that stop Claude Code committing with --no-verify, which skips every hook."
    end
    # Says what it did, in one line.
    def self.call(agent_name, local: false, base: 'HEAD')
      agent = Agents.named(agent_name)
      path = agent.settings_path(local: local)
      settings = read(path)
      return "#{path} already runs Slopbouncer. Nothing changed." if agent.installed?(settings)

      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "#{JSON.pretty_generate(agent.add(settings, agent.command(base)))}\n")
      ["Added Slopbouncer to #{path}. #{agent_name} will run it when it is about to finish.",
       (agent::AFTER if agent.const_defined?(:AFTER))].compact.join("\n")
    end

    def self.read(path)
      return {} unless File.exist?(path)

      settings = JSON.parse(File.read(path))
      raise Error, "#{path} does not hold settings Slopbouncer can add to. Nothing changed." unless settings.is_a?(Hash)

      settings
    rescue JSON::ParserError
      raise Error, "#{path} could not be read as JSON. Nothing changed."
    end
    private_class_method :read, :hook, :shell?, :by_hand, :deny
  end
end

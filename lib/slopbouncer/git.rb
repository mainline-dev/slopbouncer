# frozen_string_literal: true

require 'open3'

module Slopbouncer
  # What git knows about a change: which files it touched, and what each
  # held before and after.
  module Git
    Changed = Struct.new(:before_path, :after_path, keyword_init: true)

    # The files as staged for the next commit, in place of a commit.
    STAGED = :staged
    # What a repository with no commits yet is compared with.
    EMPTY_TREE = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'

    NOT_A_REPOSITORY = 'Not a git repository. Run it from the root of the repository you want checked.'

    # The files changed between two commits, between a commit and the working
    # tree when no second commit is given, or between a commit and what is
    # staged. A file that was added has no before path, and one that was
    # deleted has no after path.
    def self.changed(base, head = nil)
      raise Error, NOT_A_REPOSITORY unless repository?

      range = head == STAGED ? ['--cached', base] : [base, head].compact
      run('diff', '--name-status', '-M', *range).lines.map do |line|
        status, first, second = line.chomp.split("\t")
        case status[0]
        when 'A' then Changed.new(after_path: first)
        when 'D' then Changed.new(before_path: first)
        when 'R' then Changed.new(before_path: first, after_path: second)
        else Changed.new(before_path: first, after_path: first)
        end
      end
    end

    # The message of each commit on head that base lacks.
    def self.messages(base, head)
      run('log', '--format=%B%x00', "#{base}..#{head}").split("\0").map(&:strip).reject(&:empty?)
    end

    # What a file holds at a commit, as staged, or in the working tree when no
    # commit is given.
    def self.show(revision, path)
      return run('show', ":#{path}") if revision == STAGED

      revision ? run('show', "#{revision}:#{path}") : File.read(File.join(root, path))
    end

    # The commit a staged change is compared with: HEAD, or nothing at all
    # before the first commit.
    def self.staged_base
      Open3.capture3('git', 'rev-parse', '--verify', '-q', 'HEAD').last.success? ? 'HEAD' : EMPTY_TREE
    end

    # Where git runs a hook from, as the repository is set up: its own hooks
    # directory, or wherever core.hooksPath points.
    def self.hook_path(name)
      raise Error, NOT_A_REPOSITORY unless repository?

      run('rev-parse', '--git-path', "hooks/#{name}").strip
    end

    # The commit where two lines of work last met. Git says nothing when they
    # never met, so that is said here.
    def self.merge_base(first, second)
      raise Error, NOT_A_REPOSITORY unless repository?

      output, error, status = Open3.capture3('git', 'merge-base', first, second)
      return output.strip if status.success?

      raise Error, error.empty? ? "#{first} and #{second} have no commit in common." : error.lines.first.strip
    end

    # The top of the working tree, for the directory the command is in now:
    # a hook may change directory before it asks.
    def self.root
      raise Error, NOT_A_REPOSITORY unless repository?

      (@roots ||= {})[Dir.pwd] ||= run('rev-parse', '--show-toplevel').strip
    end

    # Where git keeps its own files for this repository, outside the working
    # tree.
    def self.directory
      run('rev-parse', '--git-dir').strip
    end

    def self.head
      run('rev-parse', 'HEAD').strip
    end

    # Every file in the repository at a commit, or in the working tree, new
    # files included, when no commit is given.
    def self.files(revision)
      listed = if revision == STAGED then run('ls-files', '--cached', '--full-name')
               elsif revision then run('ls-tree', '-r', '--name-only', '--full-name', revision)
               else run('ls-files', '--cached', '--others', '--exclude-standard', '--full-name')
               end
      listed.lines.map(&:chomp)
    end

    # What each of several files holds at a commit or as staged, asked of
    # git in one go, as bytes. A file git cannot give is left out.
    def self.show_all(revision, paths)
      return {} if paths.empty?

      named = paths.map { |path| revision == STAGED ? ":#{path}" : "#{revision}:#{path}" }
      output, _error, status = Open3.capture3('git', 'cat-file', '--batch', stdin_data: "#{named.join("\n")}\n", binmode: true)
      return {} unless status.success?

      place = 0
      paths.each_with_object({}) do |path, held|
        line_end = output.index("\n", place) or break held
        size = output.byteslice(place, line_end - place)[/ blob (\d+)\z/, 1]
        place = line_end + 1
        next unless size

        held[path] = output.byteslice(place, size.to_i)
        place += size.to_i + 1
      end
    end

    # The files matching a pattern that hold any of these words, at a
    # commit, as staged, or in the working tree when no commit is given.
    # whole: only where a word stands on its own, not inside a longer one.
    def self.naming(words, revision, pattern, whole: true)
      return [] if words.empty?

      where = if revision == STAGED then ['--cached']
              elsif revision then [revision]
              else ['--untracked']
              end
      wanted = words.flat_map { |word| ['-e', word] }
      output, error, status = Open3.capture3('git', 'grep', '-l', '-z', '--full-name', *(['-w'] if whole), '-F', *wanted, *where, '--',
        ":(top,glob)**/#{pattern}")
      raise Error, error.lines.first.to_s.strip unless status.success? || (status.exitstatus == 1 && error.empty?)

      output.split("\0").map { |file| revision && revision != STAGED ? file.delete_prefix("#{revision}:") : file }
    end

    # Outside a repository git answers a diff with its whole help text, so
    # this is asked first.
    def self.repository?
      Open3.capture3('git', 'rev-parse', '--is-inside-work-tree').last.success?
    end

    # When git fails, its first line of error says why. The rest is advice
    # about git's own command line.
    def self.run(*arguments)
      output, error, status = Open3.capture3('git', *arguments)
      raise Error, error.lines.first.to_s.strip unless status.success?

      output
    end
    private_class_method :repository?, :run
  end
end

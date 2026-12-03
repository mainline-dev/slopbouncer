# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'pty'
require 'tempfile'
require 'tmpdir'

# Drives the real command line against a throwaway git repository: writes
# files, commits them, and runs bin/slopbouncer over a range of commits.
class Driver
  BIN = File.expand_path('../../bin/slopbouncer', __dir__)

  Run = Struct.new(:findings, :status, :output, :error, keyword_init: true)

  def initialize
    @dir = Dir.mktmpdir('slopbouncer')
    git('init', '-q', '-b', 'main')
    git('config', 'user.email', 'test@example.com')
    git('config', 'user.name', 'Test')
    git('commit', '-q', '--allow-empty', '-m', 'start')
  end

  def remove
    FileUtils.remove_entry(@dir)
  end

  # Writes the files (path => source, or nil to delete) and commits them.
  def commit(files, message = 'change')
    files.each do |path, source|
      full = File.join(@dir, path)
      next FileUtils.rm_f(full) if source.nil?

      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, source)
    end
    git('add', '-A')
    git('commit', '-q', '--allow-empty', '--no-verify', '-m', message)
    git('rev-parse', 'HEAD').strip
  end

  # Starts a branch at HEAD and works on it.
  def branch(name)
    git('checkout', '-q', '-b', name)
  end

  # Starts a branch with no history in common with the rest.
  def unrelated_branch(name)
    git('checkout', '-q', '--orphan', name)
    git('commit', '-q', '--allow-empty', '-m', 'unrelated')
  end

  def switch_to(name)
    git('checkout', '-q', name)
  end

  def move(from, to)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, to)))
    git('mv', from, to)
    git('commit', '-q', '-m', 'move')
  end

  # Writes the files (path => source, or nil to delete) and stages them.
  def stage(files)
    files.each { |path, source| source.nil? ? FileUtils.rm_f(File.join(@dir, path)) : write(path, source) }
    git('add', '--', *files.keys)
  end

  # Commits what is staged through git, which runs the repository's hooks.
  # Off the path, the hooks find git and a shell and nothing else.
  def commit_staged(message, on_the_path:)
    path = on_the_path ? "#{File.dirname(BIN)}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}" : bare_path
    Tempfile.create('message') do |file|
      file.write(message)
      file.close
      output, error, status = Open3.capture3({ 'PATH' => path }, 'git', 'commit', '-q', '-F', file.path, chdir: @dir)
      Run.new(findings: nil, status: status.exitstatus, output: output, error: error)
    end
  end

  def last_message
    git('log', '-1', '--format=%B').strip
  end

  def undo_last_commit
    git('reset', '-q', '--soft', 'HEAD~1')
  end

  # Where git looks for a hook, relative to the repository.
  def hook_path(name)
    git('rev-parse', '--git-path', "hooks/#{name}").strip
  end

  def write_hook(name, source)
    write(hook_path(name), source)
    File.chmod(0o755, File.join(@dir, hook_path(name)))
  end

  def keep_hooks_in(directory)
    git('config', 'core.hooksPath', directory)
  end

  def write(path, source)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), source)
  end

  def read(path)
    File.read(File.join(@dir, path))
  end

  def exists?(path)
    File.exist?(File.join(@dir, path))
  end

  # Runs a command line through a shell in the repository, with the
  # slopbouncer command on the path as an installed gem would put it.
  def shell(command, input: '')
    path = "#{File.dirname(BIN)}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}"
    output, error, status = Open3.capture3({ 'PATH' => path }, 'sh', '-c', command, chdir: @dir, stdin_data: input)
    Run.new(findings: nil, status: status.exitstatus, output: output, error: error)
  end

  # Runs the command in a terminal of its own, as a person at a prompt does,
  # and gives back what the terminal showed.
  def terminal(*arguments, environment: {})
    shown = +''
    PTY.spawn(environment, RbConfig.ruby, BIN, *arguments, chdir: @dir) do |screen, _keys, pid|
      begin
        loop { shown << screen.readpartial(4096) }
      rescue EOFError, Errno::EIO
        nil
      end
      Process.wait(pid)
    end
    shown.force_encoding(Encoding::UTF_8).gsub("\r\n", "\n")
  end

  # Runs the command in a directory that is not in any git repository.
  def outside_a_repository(*arguments)
    Dir.mktmpdir('slopbouncer-nowhere') { |nowhere| slopbouncer(*arguments, from: nowhere) }
  end

  def root
    File.realpath(@dir)
  end

  def changed_in_the_working_tree
    git('status', '--porcelain', '--untracked-files=all').lines.map { |line| line[3..].strip }
  end

  def slopbouncer(*arguments, input: '', from: @dir)
    output, error, status = Open3.capture3(RbConfig.ruby, BIN, *arguments, chdir: from, stdin_data: input)
    Run.new(findings: findings_in(output), status: status.exitstatus, output: output, error: error)
  end

  private

  # A directory holding git and nothing else, with the system's shell
  # directories after it, so no slopbouncer command can be found.
  def bare_path
    @bare ||= Dir.mktmpdir('slopbouncer-bare')
    git_binary = Open3.capture2('sh', '-c', 'command -v git').first.strip
    FileUtils.ln_sf(git_binary, File.join(@bare, 'git'))
    [@bare, '/usr/bin', '/bin'].join(File::PATH_SEPARATOR)
  end

  def findings_in(output)
    JSON.parse(output)
  rescue JSON::ParserError
    nil
  end

  def git(*arguments)
    output, status = Open3.capture2e('git', *arguments, chdir: @dir)
    raise "git #{arguments.join(' ')} failed: #{output}" unless status.success?

    output
  end
end

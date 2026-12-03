# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'driver'

# What the scenarios say: a test file is one way, a change makes it another,
# and Slopbouncer flags (or does not flag) tests in it.
module SlopbouncerDSL
  TEST_FILE = 'test/test_basket.rb'

  def before_setup
    super
    @driver = Driver.new
  end

  def after_teardown
    @driver.remove
    super
  end

  # The one test file most scenarios talk about.
  def the_test_file
    TEST_FILE
  end

  # The repository before the change under review.
  def given(files)
    @base = @driver.commit(normalise(files))
  end

  # The change under review.
  def change(files)
    @driver.commit(normalise(files))
  end

  # The change under review, committed with a message of its own.
  def change_saying(message, files)
    @driver.commit(normalise(files), message)
  end

  # A change left in the working tree, as an agent leaves its work.
  def edit_without_committing(files)
    normalise(files).each { |path, source| @driver.write(path, source) }
  end

  # What Slopbouncer flags in everything since the base, committed or not.
  def flagged_since_base
    @driver.slopbouncer(@base, '--json').findings.map { |finding| finding.values_at('test', 'rule') }
  end

  # The same, run from a directory inside the repository rather than its root.
  def flagged_since_base_from(directory)
    FileUtils.mkdir_p(File.join(@driver.root, directory))
    @driver.slopbouncer(@base, '--json', from: File.join(@driver.root, directory)).findings.map { |finding| finding.values_at('test', 'rule') }
  end

  # Slopbouncer run the way a coding agent's stop hook runs it: told on
  # standard input whether it has stopped the agent once already.
  def as_the_agents_stop_hook(stopped_before: false, input: nil, agent: nil)
    @driver.slopbouncer(@base, agent ? "--agent=#{agent}" : '--agent',
      input: input || JSON.generate('stop_hook_active' => stopped_before))
  end

  # The agent's work committed as it stands, so HEAD moves on.
  def commit_the_work
    @driver.commit({})
  end

  # What the plain command prints for everything since the base.
  def reported_since_base
    @driver.slopbouncer(@base).output
  end

  # The files git sees as changed or new in the working tree.
  def changed_in_the_working_tree
    @driver.changed_in_the_working_tree
  end

  # The stop hook run from outside the repository, told where the agent is
  # working the way a harness tells it: in the hook's input.
  def as_the_agents_stop_hook_from_elsewhere
    @driver.slopbouncer(@base, '--agent', from: Dir.tmpdir,
      input: JSON.generate('stop_hook_active' => false, 'cwd' => @driver.root))
  end

  # Sets an agent up in the repository, as a person would from its root.
  def install(agent, *flags)
    @driver.slopbouncer('install', agent, *flags)
  end

  # The commit hook set up as `slopbouncer install` does, for the agent named
  # if one is.
  def install_the_commit_hook(*arguments)
    @driver.slopbouncer('install', *arguments)
  end

  # Files staged for the next commit, written to the working tree too.
  def stage(files)
    @driver.stage(normalise(files))
  end

  # What is staged, committed through git and its hooks as a person or an
  # agent commits it. Off the path, the slopbouncer command cannot be found.
  def commit_staged(message, on_the_path: true)
    @driver.commit_staged(message, on_the_path: on_the_path)
  end

  def committed_as?(message)
    @driver.last_message == message
  end

  def undo_the_last_commit_keeping_it_staged
    @driver.undo_last_commit
  end

  # The commit-msg hook git runs, wherever the project keeps its hooks.
  def commit_hook
    @driver.read(@driver.hook_path('commit-msg'))
  end

  def have_commit_hook(source)
    @driver.write_hook('commit-msg', source)
  end

  def keep_hooks_in(directory)
    @driver.keep_hooks_in(directory)
  end

  # What `slopbouncer stats --json` counts.
  def stats
    JSON.parse(@driver.slopbouncer('stats', '--json').output)
  end

  def have_file(path, content)
    @driver.write(path, content)
  end

  def file(path)
    @driver.read(path)
  end

  def file_exists?(path)
    @driver.exists?(path)
  end

  # The commands a settings file runs when the agent stops, whichever agent's
  # file it is: Claude Code nests them under hooks.Stop, Gemini CLI under
  # hooks.AfterAgent, and Cursor lists them under hooks.stop.
  def stop_hooks_in(path)
    hooks = JSON.parse(file(path)).fetch('hooks')
    return hooks.fetch('stop').map { |hook| hook['command'] } if hooks.key?('stop')

    (hooks['Stop'] || hooks.fetch('AfterAgent')).flat_map { |entry| entry['hooks'].map { |hook| hook['command'] } }
  end

  # Runs the Slopbouncer hook a settings file holds, the way the agent's
  # harness would: through a shell, with the command on the path, and what
  # the harness tells a stop hook on standard input.
  def run_stop_hook_from(path, input = { 'stop_hook_active' => false })
    command = stop_hooks_in(path).find { |hook| hook.include?('slopbouncer') }
    @driver.shell(command, input: JSON.generate(input))
  end

  def move(from, to)
    @driver.move(from, to)
  end

  def configure(yaml)
    @driver.write('.slopbouncer.yml', yaml)
  end

  # What Slopbouncer flags in the change: [test name, rule] pairs.
  def flagged
    run_slopbouncer.findings.map { |finding| finding.values_at('test', 'rule') }
  end

  def findings
    run_slopbouncer.findings
  end

  def run_slopbouncer(*flags)
    @driver.slopbouncer("#{@base}..HEAD", '--json', *flags)
  end

  # Work goes on in a branch from here, as a person starts a feature.
  def branch_off(name)
    @driver.branch(name)
  end

  # A branch that shares no commit with the others.
  def start_unrelated(name)
    @driver.unrelated_branch(name)
  end

  # Later work goes onto this branch.
  def back_on(name)
    @driver.switch_to(name)
  end

  # What Slopbouncer flags in a range written as a person writes it, such
  # as main..work or main...work: [test name, rule] pairs.
  def flagged_in(range)
    @driver.slopbouncer(range, '--json').findings.map { |finding| finding.values_at('test', 'rule') }
  end

  # The command over the range since the base, failing on anything flagged.
  def checked_strictly
    @driver.slopbouncer("#{@base}..HEAD", '--strict')
  end

  # The command given only the base, as for work some of it not yet
  # committed, failing on anything flagged.
  def checked_strictly_since_base
    @driver.slopbouncer(@base, '--strict')
  end

  # What Slopbouncer flags in the change: [test name, rule, reason] for
  # each, the reason nil where no commit gives one.
  def flagged_with_reasons
    run_slopbouncer.findings.map { |finding| finding.values_at('test', 'rule', 'reason') }
  end

  # What the command prints when not asked for JSON.
  def plain_report
    @driver.slopbouncer("#{@base}..HEAD").output
  end

  # What a person sees when they run the command at a terminal.
  def shown_in_a_terminal(*flags, environment: {})
    @driver.terminal("#{@base}..HEAD", *flags, environment: environment)
  end

  # What the command prints when its output goes to another program.
  def piped(*flags)
    @driver.slopbouncer("#{@base}..HEAD", *flags).output
  end

  # The command run somewhere that is not a git repository.
  def slopbouncer_outside_a_repository(*arguments)
    @driver.outside_a_repository(*arguments)
  end

  # The command with exactly these arguments.
  def slopbouncer_with(*arguments)
    @driver.slopbouncer(*arguments)
  end

  private

  # A bare string is the one test file the scenarios mostly talk about.
  def normalise(files)
    files.is_a?(String) ? { TEST_FILE => files } : files
  end
end

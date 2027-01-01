# frozen_string_literal: true

require 'json'
require 'yaml'
require_relative 'slopbouncer/version'
require_relative 'slopbouncer/git'
require_relative 'slopbouncer/languages'
require_relative 'slopbouncer/compare'
require_relative 'slopbouncer/trip'
require_relative 'slopbouncer/explained'
require_relative 'slopbouncer/agents'
require_relative 'slopbouncer/install'
require_relative 'slopbouncer/commit_hook'
require_relative 'slopbouncer/terminal_report'

# A static check that flags tests which got weaker in a change, so a person
# can decide whether that was intended.
module Slopbouncer
  class Error < StandardError; end

  # A project's own settings, at the root of the repository, read as the
  # change has them:
  #   assertions: the names of its helper methods that count as assertions.
  #   equivalents: groups of assertion names that make the same check.
  CONFIG = '.slopbouncer.yml'

  TEST_FILE = Languages::Ruby::TEST_FILE
  TEST_DIRECTORY = Languages::Ruby::TEST_DIRECTORY

  # How many findings a coding agent is told about in full.
  TOLD_TO_AN_AGENT = 20

  USAGE = 'Give a range of commits, such as main..HEAD, or one commit to compare the working tree with, such as HEAD'

  # The findings for the commits in a range such as main..HEAD, or for
  # everything since one commit, committed or not, when given just that.
  def self.check(target)
    findings_between(*range(target))
  end

  # What a target compares: the commit where a and b last met with b, for a
  # range written a..b or a...b, and for one commit a given alone, where it
  # and HEAD last met with the working tree. Either way it is the work on
  # one side that the other lacks, as git log reads a..b, so work done on a
  # meanwhile is not taken for the other side undoing it.
  def self.range(target)
    raise Error, USAGE if target.empty?
    return [Git.merge_base(target, 'HEAD'), nil] unless target.include?('..')

    base, head = target.split(/\.{2,3}/, 2)
    raise Error, USAGE if base.empty? || head.to_s.empty?

    [Git.merge_base(base, head), head]
  end

  # The findings for a target, each with the reason the "Test changes:"
  # section of a commit in the range gives it, or nil. Given one commit, the
  # commits since it on HEAD are read; work not yet committed has no message.
  def self.explained(target)
    base, head = range(target)
    findings = findings_between(base, head)
    [findings, ChangeReasons.reasons(Git.messages(base, head || 'HEAD'), findings)]
  end

  # The findings for what is staged for the next commit, as the commit hook
  # reads it: only what git will commit, whatever else is in the working tree.
  def self.check_staged
    findings_between(Git.staged_base, Git::STAGED)
  end

  def self.findings_between(base, head)
    settings = settings(head)
    helpers = settings.fetch('assertions', [])
    equivalents = settings.fetch('equivalents', [])
    changes = Git.changed(base, head)
    # What each file held, asked of git once however often it is read.
    held = Hash.new { |kept, (revision, path)| kept[[revision, path]] = Git.show(revision, path) }
    results = changes.filter_map do |changed|
      changed = out_of_the_tests(changed)
      paths = [changed.before_path, changed.after_path].compact
      file = paths.last
      language = Languages.of(file)
      next unless language && paths.all? { |path| language.test_file?(path) }

      was = held[[base, changed.before_path]] if changed.before_path
      now = held[[head, changed.after_path]] if changed.after_path
      broken = unreadable(file, now, language.tests)

      # A version before the change that did not parse held nothing that can
      # be compared, so the file is read as new and a fix to it goes through.
      was = nil if was && language.tests.unreadable(was)
      before = was ? language.tests.in(was, helpers: helpers) : []
      next [file, broken] if broken && (language.named_for_tests?(file) || before.any?)

      [file, Compare.call(file, before, now ? language.tests.in(now, helpers: helpers) : [], equivalents: language.equivalents(equivalents))]
    end
    found = results.flat_map { |_file, result| result.findings } + deleted(results) +
            equivalents_changed(changes, base, head) + stops_changed(changes, base, head) +
            helpers_changed(changes, base, head, helpers, held)
    Trip.mark(found, settings)
  end

  # A method the tests define whose body changed, and that tests assert
  # through, is reported once with how many tests depend on it. Slopbouncer
  # cannot judge such a change, so it asks for it to be looked at.
  def self.helpers_changed(changes, base, head, helpers, held)
    read = {}
    through = ->(language, file, source = nil) { read[file] ||= through_at(head, file, language, helpers, source) }
    changes.flat_map do |changed|
      language = Languages.among_tests(changed.after_path) if changed.before_path && changed.after_path
      language ? changed_helpers(changed, [base, head], helpers, language, through, held) : []
    end
  end

  def self.changed_helpers(changed, range, helpers, language, through, held)
    base, head = range
    was = language.tests.methods_in(held[[base, changed.before_path]])
    source = held[[head, changed.after_path]]
    now = language.tests.methods_in(source)
    altered = now.keys.select { |name| was.key?(name) && was[name] != now[name] }
    return [] if altered.empty?

    tests = dependants_of(source, altered, head, helpers, language, through)
    altered.filter_map do |name|
      count = tests.count { |names| names.include?(name) }
      next if count.zero?

      Compare::Finding.new(file: changed.after_path, test: name, rule: 'helper_changed',
        detail: "#{name} changed, and #{count} #{count == 1 ? 'test asserts' : 'tests assert'} through it. " \
                'Slopbouncer cannot judge a change to a helper, so look at this one.')
    end
  end

  # The tests that could call a helper, each as the names its assertions go
  # through: those in its own file when it holds tests, and otherwise those
  # in every test file that names it, each file read once however many
  # helpers changed. Files are read for those names alone, and asked of git
  # together, so that a change to a helper a whole suite calls costs about
  # what any other change does.
  def self.dependants_of(source, altered, head, helpers, language, through)
    own = language.tests.through(source, helpers: helpers)
    return own if own.any?

    files = language.test_files_naming(altered, head)
    held = language.held(files, head)
    files.flat_map { |file| through.call(language, file, held[file]) }
  end

  def self.through_at(head, file, language, helpers, source = nil)
    language.tests.through(source || Git.show(head, file), helpers: helpers)
  rescue Errno::ENOENT
    []
  end

  # Declaring assertions equivalent quiets Slopbouncer about them, so a
  # change to what is declared is a finding of its own, naming each group of
  # names added and removed.
  def self.equivalents_changed(changes, base, head)
    changed = changes.find { |file| [file.before_path, file.after_path].include?(CONFIG) }
    return [] unless changed

    was = declared(changed.before_path && Git.show(base, changed.before_path))
    now = declared(changed.after_path && Git.show(head, changed.after_path))
    said = (now - was).map { |group| "added #{group.join(' = ')}" } + (was - now).map { |group| "removed #{group.join(' = ')}" }
    return [] if said.empty?

    [Compare::Finding.new(file: CONFIG, test: 'equivalent assertions', rule: 'equivalents_changed', detail: said.join('; '))]
  end

  # Saying which rules stop a commit changes what Slopbouncer stops, so a
  # change to what is said is a finding of its own, and always a stop.
  def self.stops_changed(changes, base, head)
    changed = changes.find { |file| [file.before_path, file.after_path].include?(CONFIG) }
    return [] unless changed

    was = parsed(changed.before_path && Git.show(base, changed.before_path))
    now = parsed(changed.after_path && Git.show(head, changed.after_path))
    said = Trip.changed(was, now)
    said ? [Compare::Finding.new(file: CONFIG, test: 'what stops a commit', rule: 'stops_changed', detail: said)] : []
  end

  def self.parsed(text)
    settings = text ? YAML.safe_load(text) : {}
    settings.is_a?(Hash) ? settings : {}
  rescue Psych::Exception => e
    raise Error, "#{CONFIG} could not be read: #{e.message}"
  end

  # The groups of equivalent names a settings file declares, each in order.
  def self.declared(text)
    groups = text ? (YAML.safe_load(text) || {}).fetch('equivalents', []) : []
    groups.map { |group| Array(group).map(&:to_s).sort }
  rescue Psych::Exception => e
    raise Error, "#{CONFIG} could not be read: #{e.message}"
  end

  # A test file that does not parse after the change cannot be checked, since
  # what parses is only part of it, so the file is reported once as
  # unreadable, with where it stopped parsing, and nothing else.
  def self.unreadable(file, now, tests)
    error = tests.unreadable(now) if now
    return unless error

    finding = Compare::Finding.new(file: file, test: 'whole file', rule: 'unreadable', detail: "could not be parsed after the change, at #{error}")
    Compare::Result.new(findings: [finding], gone: [], fresh: [])
  end

  # A test file moved to where no test is looked for, such as lib/, is read as
  # deleted: its tests no longer run.
  def self.out_of_the_tests(changed)
    return changed unless changed.before_path && changed.after_path
    return changed unless Languages.of(changed.before_path) && Languages.of(changed.after_path) != Languages.of(changed.before_path)

    Git::Changed.new(before_path: changed.before_path)
  end

  # A test that has gone from one file is deleted unless the same test, body
  # for body, is new in another file of the same change.
  def self.deleted(results)
    moved = results.flat_map { |_file, result| result.fresh.map(&:body) }
    results.flat_map do |file, result|
      result.gone.reject { |test| moved.include?(test.body) }.map { |test| Compare.deleted(file, test) }
    end
  end

  # The project's settings, as the change has them, like the tests: staged at
  # commit time, in the last commit of a range, and at the root of the working
  # tree for work not yet committed, wherever the command runs. A settings file
  # left out of what is checked would otherwise quiet a finding with no record
  # of it.
  def self.settings(head)
    text = if head then (Git.show(head, CONFIG) if Git.files(head).include?(CONFIG))
           elsif File.exist?(File.join(Git.root, CONFIG)) then Git.show(nil, CONFIG)
           end
    text ? YAML.safe_load(text) || {} : {}
  rescue Psych::Exception => e
    raise Error, "#{CONFIG} could not be read: #{e.message}"
  end

  def self.run(arguments, input: $stdin)
    return said(help) if arguments.intersect?(%w[--help -h])
    return said("slopbouncer #{VERSION}") if arguments.intersect?(%w[--version -v])

    words = arguments.reject { |argument| argument.start_with?('--') }
    return install(words.drop(1), arguments) if words.first == 'install'
    return CommitHook.call(words[1].to_s) if words.first == 'commit-msg'
    return stats(arguments) if words.first == 'stats'

    target = words.first
    agent = arguments.find { |argument| argument == '--agent' || argument.start_with?('--agent=') }
    return stop_hook(target.to_s, input, agent.split('=', 2)[1] || Agents::DEFAULT) if agent

    findings, reasons = explained(target.to_s)
    unexplained = findings.zip(reasons).filter_map { |finding, reason| finding unless reason }
    puts printed(unexplained, findings.zip(reasons).select(&:last), arguments)
    arguments.include?('--strict') && unexplained.any? { |finding| Trip.stop?(finding) } ? 1 : 0
  rescue Error => e
    warn e.message
    2
  end

  def self.said(text)
    puts text
    0
  end

  def self.help
    <<~HELP
      Slopbouncer flags tests that got weaker in a change. It reads the code and never runs it.

      Usage:
        slopbouncer main..HEAD       the commits on HEAD that main lacks: from where they
                                     last met to HEAD (main...HEAD means the same)
        slopbouncer HEAD             everything since one commit, committed or not
        slopbouncer install          set up the commit hook in this repository
        slopbouncer install AGENT    the commit hook, and for claude-code a rule denying --no-verify
        slopbouncer stats            how often the commit hook has stopped a commit

      Options:
        --json           print the findings as JSON
        --strict         exit with 1 when anything is flagged that no commit message in the range explains
        --all            at a terminal, list every finding however many there are
        --color          use the terminal layout, in colour, wherever the output goes
        --agent=NAME     run as that coding agent's turn-end hook
        --turn-end       with install AGENT, set up its turn-end hook instead: #{Agents::ALL.keys.join(', ')}
        --local          with install claude-code, keep what it adds out of the shared settings
        -h, --help       print this
        -v, --version    print the version
    HELP
  end

  # JSON when asked for it. Otherwise laid out for a person when the output is
  # a terminal or colour is asked for, and one plain line for each finding
  # when it goes to another program. What a program reads is always complete;
  # what a person reads is counted up when it is long, unless they ask for all.
  # Explained findings come after the rest, each with its reason.
  def self.printed(findings, explained, arguments)
    if arguments.include?('--json')
      return JSON.pretty_generate(findings.map { |finding| finding.to_h.compact } +
        explained.map { |finding, reason| finding.to_h.compact.merge(reason: reason) })
    end

    reasons = explained.map { |finding, reason| "#{listed([finding])}: explained: #{reason}" }
    [unexplained_shown(findings, explained, arguments), reasons.join("\n")].compact.reject(&:empty?).join("\n\n")
  end

  # One plain line for each finding, what stops first, and each note marked
  # as one, so a program reading the lines can tell them apart.
  def self.listed(findings)
    stops, notes = findings.partition { |finding| Trip.stop?(finding) }
    [report(stops), report(notes).gsub(/^(?=.)/, 'note: ')].reject(&:empty?).join("\n")
  end

  # The findings nothing explains, as printed or laid out. At a terminal,
  # with only explained findings, there is nothing to lay out.
  def self.unexplained_shown(findings, explained, arguments)
    asked = arguments.intersect?(%w[--color --colour])
    return listed(findings) unless asked || $stdout.tty?
    return if findings.empty? && explained.any?

    TerminalReport.call(findings, colour: asked || ENV['NO_COLOR'].to_s.empty?, all: arguments.include?('--all'))
  end

  # Sets the commit hook up in the current repository, for a coding agent if
  # one is named: slopbouncer install claude-code. With --turn-end, sets up
  # that agent's turn-end hook instead.
  def self.install(words, arguments)
    local = arguments.include?('--local')
    if arguments.include?('--turn-end')
      raise Error, "Say which agent's turn-end hook to set up: #{Agents::ALL.keys.join(', ')}" if words.empty?

      puts Install.call(words.first, local: local)
    else
      puts Install.commit_hook(words.first, local: local)
    end
    0
  rescue Error => e
    warn e.message
    2
  end

  # The counts the commit hook has logged, as lines, or as JSON when asked.
  def self.stats(arguments)
    totals = CommitLog.totals
    return said(JSON.pretty_generate(totals)) if arguments.include?('--json')

    said(<<~STATS)
      Commits checked: #{totals['checked']}
      Stopped: #{totals['stopped']}
      Findings: #{totals['findings']}
      Noted, without stopping: #{totals['notes']}
      Explained in the commit message: #{totals['explained_in_message']}
      Reason offered from memory: #{totals['reason_offered_from_memory']}
      Not checked, because Slopbouncer could not run: #{totals['not_checked']}
    STATS
  end

  # Run as a coding agent's stop hook. The agent is stopped from finishing
  # once and told what it weakened, in the way its own harness expects, and
  # only about what it has not been told already. A mistake in how the hook
  # is set up never stops the agent: it is said on standard error and the
  # agent is let finish.
  def self.stop_hook(target, input, agent_name)
    agent = Agents.named(agent_name)
    told = hook_input(input)
    return 0 if agent.stopped_before?(told)

    stops, notes = Dir.chdir(working_directory(told)) do
      found, noted = check(target).partition { |finding| Trip.stop?(finding) }
      [Explained.unseen(found), noted]
    end
    return 0 if stops.empty?

    output, error, status = agent.block(to_the_agent(stops, target, notes))
    print output
    warn error unless error.empty?
    status
  rescue Error => e
    warn e.message
    0
  end

  # Where the agent says it is working, when its harness says so on the
  # hook's input. Some harnesses run hooks from somewhere else.
  def self.working_directory(told)
    said = told['cwd'] || Array(told['workspace_roots']).first
    said.is_a?(String) && File.directory?(said) ? said : Dir.pwd
  end

  # What the agent's harness passes the hook on standard input, if anything.
  def self.hook_input(input)
    text = input.tty? ? '' : input.read.to_s
    parsed = text.strip.empty? ? {} : JSON.parse(text)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end

  # A coding agent is told about the first few findings, since a mechanical
  # rewrite can make hundreds, and how to list the rest. It is asked about
  # what stops. What is only different is told it after, and asks nothing.
  def self.to_the_agent(findings, target, notes = [])
    more = findings.size - TOLD_TO_AN_AGENT
    rest = "\nand #{more} more. Run `slopbouncer #{target}` to list them all.\n" if more.positive?
    <<~MESSAGE
      Slopbouncer: this change looks to weaken #{findings.size} existing #{findings.size == 1 ? 'test' : 'tests'}.

      #{report(findings.first(TOLD_TO_AN_AGENT))}
      #{rest}
      For each one, do one of two things before you finish:
      1. Put the test back as it was, and make the code pass it.
      2. Leave the change, and tell the person which behaviour changed and why the test had to change with it.
      #{noted(notes, 'You are not asked about these')}
    MESSAGE
  end

  # How many notes are shown beside what stops.
  NOTED = 10

  # The notes, said briefly: what checks something different, and that
  # nothing is held up for it.
  def self.noted(notes, unasked)
    return '' if notes.empty?

    tests = notes.map { |note| [note.file, note.test] }.uniq.size
    more = "\nand #{notes.size - NOTED} more." if notes.size > NOTED
    "\n#{tests} #{tests == 1 ? 'test checks' : 'tests check'} something different. #{unasked}:\n\n#{report(notes.first(NOTED))}#{more}"
  end

  def self.report(findings)
    findings.map { |finding|
      what = finding.before ? "#{finding.before} → #{finding.after}" : finding.detail
      "#{finding.file}: #{finding.test}: #{finding.rule}: #{what}"
    }.join("\n")
  end
  private_class_method :range, :explained, :unexplained_shown, :findings_between, :unreadable, :out_of_the_tests, :deleted, :helpers_changed, :changed_helpers, :dependants_of, :through_at, :equivalents_changed, :stops_changed, :parsed, :declared, :settings, :listed, :said, :help, :printed, :install, :stats, :stop_hook, :working_directory, :hook_input, :to_the_agent
end

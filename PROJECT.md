Slopbouncer: a static check that catches tests which got weaker.

Purpose
Coding agents make checks pass. One way is to weaken the test.
Slopbouncer is a commit hook and a tripwire. A commit that makes an
existing test check less is stopped until its message says which
behaviour changed and why,
whoever made it: a person, or an agent working for one. The reasons
then sit in the history beside the change. The same check runs as a
plain command in a pipeline, as the backstop to the hook, and reports
the tests a change made weaker so a person can decide whether that
was intended. A coding agent can also be checked each time it is
about to finish, with a turn-end hook, which is off unless set up.
Mutation testing is the slow, thorough check behind all of them.

Principles
- Static analysis only. It reads code and never runs it.
- Diff-aware. It compares each test before and after the change. At
  commit time the change is what is staged, whatever else is in the
  working tree.
- Tests changing alongside code is normal: that is what test-driven
  development looks like. Adding tests is never flagged.
- A weakened test can be the right change. The commit hook asks for
  the reason and lets the commit through once it is given. The
  pipeline command reads the same reasons from the commits in the
  range, flags the rest for review, and fails a build only with
  --strict.
- The reason is in the commit that lands. A reason given in a commit
  that went through is remembered, and when the same change is
  stopped again its line comes filled in, ready to paste. A change
  to the assertions declared equivalent never comes filled in, since
  it changes what Slopbouncer will flag.
- A broken setup never stops a commit. When the hook cannot run, it
  says the commit was not checked, lets it through and logs it.
- It is a tripwire, not a stream of notes. A finding stops a change
  only when a test checks less, or could not be checked. A test that
  checks something different is noted and asks for nothing. Stopping
  for every finding stopped about one test-touching commit in four,
  and in fewer than half of those did a test check less.
- It is honest about its limit: it catches tests that are visibly
  weaker. A test that looks thorough and checks nothing needs
  mutation testing.

How it works
1. Ask git which files changed: between two commits, from a commit to
   the working tree, or, in the commit hook, from HEAD to what is
   staged. Keep test files.
2. Fetch the old and new contents of each (git show base:path, and
   git show head:path, or git show :path for what is staged).
3. Parse both into syntax trees: Ruby with Prism, Python with the
   gem's own parser.
4. Reduce each tree to a table of tests: name, assertions, expected
   values, subjects and skip markers.
5. Compare the two tables by test name, and by body for a test that
   was renamed or moved, and report differences.
6. In the commit hook, drop the findings the message's "Test
   changes:" section names with a reason. Stop the commit if any are
   left, offering any reason remembered for them, and log the run
   either way. Remember the reasons once a commit goes through.

Rules
Stops: assertion_removed, test_deleted, skip_added, no_assertions,
unreadable, equivalents_changed, stops_changed. Notes:
expected_value_changed, subject_changed, assertion_changed,
helper_changed. A project moves a rule across under stops or notes in
.slopbouncer.yml.
- assertion_removed: an assertion is gone from a test that still
  exists, or was swapped for one given less or about something else.
- expected_value_changed: the value an assertion expects was edited.
- subject_changed: the thing an assertion checks was edited.
- assertion_changed: an argument was edited in an assertion it cannot
  read sides into, such as a project's own helper, or an assertion
  was turned into another kind about the same thing, given as much.
- unreadable: a test file does not parse after the change, so it was
  not checked. Reported once for the file. A file that parses again
  is read as new.
- test_deleted: a test, or its whole file, was deleted, or the file
  was moved out of the test directories.
- skip_added: a test was marked to be skipped or pending.
- no_assertions: a test the change touched asserts nothing.
- equivalents_changed: the assertions declared equivalent in
  .slopbouncer.yml changed.
- helper_changed: a method defined in the tests changed, and tests
  assert through it. Reported once, with how many tests depend on it.
- stops_changed: what stops a commit was changed in .slopbouncer.yml.

Rules, later
- New test that would pass against the previous commit's code. This
  needs a test run, so it is an optional pipeline step, kept out of
  the static check.
- Scenario or feature files changed by anyone other than their owner.
- Red-before-green record: read a coding agent's run log and report
  whether a failing run of the new test came before a passing one.
- Rows removed from table-driven or parameterised tests.
- A stub added so an assertion checks the stub instead of the code:
  allow(prices).to receive(:for).and_return(5) before expect(total).
- A let, fixture or setup value changed so an unchanged assertion
  passes against different data.
- A rescue added round an assertion, so its failure is swallowed.

Noticed in the 0.6.0 work, not done
- A "Test changes:" line naming a test the change does not report
  reads as a line naming only the file, so it explains the deleted
  tests in that file.
- A commit-msg hook with no #! line is left alone by install, like a
  hook in another language. Check whether git runs such a hook with
  sh; if so, install could add its line.
- At a terminal, explained findings are listed as plain lines after
  the layout, not laid out by file.

Known awkward cases
- Renamed tests: matched on their bodies when only the name or the
  file changed. A test renamed and edited in one change reads as one
  test deleted and another added.
- Assertions inside helpers: a project lists its own helper names
  that count as assertions in .slopbouncer.yml, and a changed helper
  is reported once as helper_changed.
- Legitimate removals: a feature deleted along with its tests. The
  commit hook lets these through once the message gives the reason,
  and the pipeline command flags them for review.
- git commit --no-verify, or -n, skips every hook, and git -c
  core.hooksPath can point git at none. A person may choose to. For
  Claude Code, install adds rules that deny these wherever they come
  in a git commit command, but a Bash rule matches the command as
  written, so git -C . commit -n or -an gets past it. For every agent,
  the pipeline command is the backstop.
- The hook needs the slopbouncer command on the PATH of whatever
  commits, which for a desktop git client or an agent's sandbox may
  differ from the terminal's. Without it the commit goes through,
  marked as not checked.

Where it stands, after 0.6.1
- Ruby, so it could run on Mainline's history: Minitest, as it blocks
  or test_ methods, and RSpec.
- Python: pytest and unittest, with the assertions of mock, numpy,
  pandas and Django. It is read by a parser of its own, written in
  Ruby, so the gem needs no Python on the machine. A second language
  turned out to be more than a short list of what counts as a test
  and an assertion: most of the work was in reading the same check
  written two ways as one check. Rows of parametrized and
  table-driven tests are read for Python, which for Ruby is still to
  come. Not yet run inside a Python project.
- A commit hook: `slopbouncer install` sets up git's commit-msg hook
  wherever core.hooksPath points, adding one line to a shell hook
  the project already has. A hook in another language is left alone,
  and install prints the line to add by hand. `slopbouncer install
  claude-code` also denies Claude Code --no-verify.
- A command line: `slopbouncer main..HEAD` prints findings and exits
  non-zero only with --strict. It keeps the hook's policy: a finding
  a commit message in the range explains is listed with its reason,
  and --strict fails only on what nothing explains.
- `slopbouncer stats` counts the commits the hook checked and
  stopped, and why the others went through.
- Turn-end hooks for Claude Code, Cursor, Gemini CLI and Codex, set
  up with `slopbouncer install AGENT --turn-end`.
- No GitHub app and no report format yet.

Later stages
- Python run in a project of its own for a few weeks, as Ruby was in
  Mainline, and its limits in the README worked through.
- TypeScript and Go, and Gherkin step definitions.
- SARIF output, so GitHub shows findings on the changed lines.
- A GitHub Action, then a GitHub app that comments on pull requests.

First experiment
Run across the 706 commits in Mainline's history that touch a test,
it flagged 210. In a sample of those, every finding was a real
change to a test and every one looked intended. The README reports
this.

Next experiment
With the commit hook in a project, `slopbouncer stats` gives the
same measure going forward: how often a commit is stopped, how often
the reason is given in the message, and how often a stopped commit
is offered a reason from memory. Run it in Mainline for a few weeks and write up the
result.

Prior art
- Linters already flag empty or skipped tests in one language at a
  time: ESLint's Jest plugin (expect-expect), RuboCop (Minitest and
  RSpec cops), SonarQube, PHPUnit's risky tests. None compare two
  versions of a test.
- ast-grep searches code by structure using tree-sitter with YAML
  rules. Useful for trying out single-file rules. It cannot compare
  versions.
- "Tests as data", Matteo Vaccari, martinfowler.com, November 2026:
  states the problem and proposes protecting test data files.

Repository
- mainline-dev/slopbouncer.
- Licence: MIT.

Working method
One scenario at a time. Write the acceptance scenarios first, for
example "a commit removes an assertion from an existing test, so it
is stopped" and "a commit adds a test with new code, so it goes
through". Get them failing before writing code.

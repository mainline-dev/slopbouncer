# Changelog

What changed in each version of Slopbouncer.

## 0.8.1 - 2027-01-01

- The GitHub Action no longer fails a job by default. When a test checks less and no commit message says why, it puts a warning on the run and lists each finding in the job's summary. Set `strict: true` to have it fail the job, as it did in 0.8.0. A pipeline is told; the commit hook is what asks for the reason.

## 0.8.0 - 2027-01-01

- The pre-commit framework can install Slopbouncer as a commit hook: a project names this repository in its `.pre-commit-config.yaml`. See "With pre-commit, or as a GitHub Action" in the README.
- A GitHub Action, `mainline-dev/slopbouncer`, runs the plain command with `--strict` on a pull request's commits or a push's.

- This changes what a released version does for Ruby projects. Slopbouncer is now a tripwire: the commit hook stops a commit only when a test checks less, or could not be checked. `assertion_removed`, `test_deleted`, `skip_added`, `no_assertions`, `unreadable` and `equivalents_changed` stop, as before. `expected_value_changed`, `subject_changed`, `assertion_changed` and `helper_changed` are now notes: they are listed, marked as not stopping the commit, and need no reason in the commit message. Before, every finding stopped the commit. To have every rule stop again, put this in `.slopbouncer.yml`:

  ```yaml
  stops:
    - expected_value_changed
    - subject_changed
    - assertion_changed
    - helper_changed
  ```

- The turn-end hook sends an agent back only for what stops, and tells it what only changed without asking about it. `--strict` fails only on a stop that no commit message explains. The plain command lists stops first and then notes, each note line starting `note: `, and at a terminal lays the two out apart, each with its own count. In `--json` every finding has a `kind`, `stop` or `note`. `slopbouncer stats` counts notes apart, as "Noted, without stopping", and `notes` in `--json`.
- `.slopbouncer.yml` takes `stops`, rules that stop as well, and `notes`, rules that only note. A change to either is a finding of its own, `stops_changed`, which always stops, as `equivalents_changed` does.
- An assertion turned into another kind is `assertion_changed`, a note, when the test has a new assertion about the same thing that is given at least as many arguments, as `refute_empty items` turned into `assert_equal [2, 3], items` is, or `to eq(5)` turned into `not_to eq(5)`. Before, it was `assertion_removed`. It is still `assertion_removed` when the new one is given less, as `assert_equal 5, total` turned into `assert total` is, when it is about something else, and when the old one is a helper Slopbouncer cannot read sides into.
- `skip_added` is reported for a test that was already skipped one way and is given another: a second `skip` in a Ruby test, a second skip decorator or a condition widened with `or` in a Python one, one more `pytest.importorskip()` or `pytest.skip()` at the top of a Python file, and an `if` or `unless` newly wrapped round a test in either language, such as `if RUBY_VERSION >= '3.2'`. Before, only a test that was not skipped at all and became so was reported. A skip or a guard taken away is never flagged.
- A commit that changes a helper a whole suite asserts through is checked in about the time any other commit is. Counting the tests that assert through the helper read every test file in full, one git call each: on a suite of 400 test files that took 21 seconds, and now takes just over one. Git is asked which test files name the helper, those are fetched together, and each is read only for the names its assertions go through. What is reported is the same.
- Python tests are read: pytest and unittest. A change to a Python test file is reported under the same rules as a change to a Ruby one, and the commit hook, the turn-end hook, the plain command, the reasons in commit messages and `.slopbouncer.yml` work on it the same way. A commit that changes Ruby and Python test files reports both. Nothing changes for Ruby files.
- Python is read by a parser written in Ruby that comes in the gem. Slopbouncer never calls Python, so a machine needs no Python to check a Python project, and the gem installs as before. The parser reads Python 3 up to 3.14 and Python 2.
- A Python test file is `test_*.py`, `*_test.py`, `*_tests.py`, `tests.py`, or any `.py` file under a `tests` or `test` directory. `conftest.py` is never a test file. A test is a function whose name starts with `test`, at the top of a file or in a class, named with its class as `TestBasket test_total`.
- In Python an assertion is an `assert` statement, a unittest `self.assert...` method, `pytest.raises` and its like, a mock's `assert_called...`, any other call whose name starts with `assert`, Playwright's `expect(...)` chain, a whole-statement call whose name starts with `check`, `verify` or `expect`, a call to a function in the same file that itself asserts, and any function named in `.slopbouncer.yml`. unittest's methods are read as the comparison they make, so `self.assertEqual(total, 5)` and `assert total == 5` are one check.
- `skip_added` is reported for Python's skip and xfail decorators, `pytest.skip()` and `self.skipTest()` in a body, `raise SkipTest`, and `pytestmark`.
- Each row a Python test is parametrized with is read as a check of its own: a row removed is `assertion_removed` and a value edited in one is `expected_value_changed` or `subject_changed`. So is each row of a table a test loops over and asserts about.
- A changed Python helper is `helper_changed` when assertions call it, and so is a changed fixture that assertions take what they expect from. A fixture that only sets up what is checked is left alone.
- A name a Python assertion is given whole, as `result` and `expected` are in `assert_frame_equal(result, expected)`, is read as what the test last set it to, so an edit to that line is `expected_value_changed` or `subject_changed`. What a `pytest.raises` block runs is the thing that check is about, so an edit to it is `subject_changed`.
- A Python test that asserts nothing is `no_assertions` only when a change touches a call it makes, and not when it touches a line that only sets something up.
- The message a Python assertion shows when it fails is not part of what it checks, so editing one is not flagged.
- A Python test rewritten without changing what it checks is not flagged: reformatted, its strings filled in another way, moved between unittest's assertions and `assert`, a variable renamed or pulled out, moved into or out of a class. The README lists what is read as the same.
- A file's contents are asked of git once in a run, where a changed test file was asked for twice.

## 0.6.1 - 2026-12-04

- One commit given alone, as in `slopbouncer origin/main`, is read from where the branch left it, as a range is. Before, it was compared with that commit as it is now, so tests added on `main` since the branch began were reported as deleted. The commit messages since then are read too, so a reason given in one of them explains its finding. Work not yet committed has no message.
- A commit stopped for several weakened checks in one test asks for one "Test changes:" line for that test. Before, it printed the same line once for each check, though one line explained them all.
- A change that makes a broken test file parse again goes through. Before, it was stopped as `unreadable`, because the version before the change did not parse. Only a file that does not parse after the change is reported now. `unreadable` is shown in red at a terminal.

## 0.6.0 - 2026-12-04

- The commit hook no longer lets a change through on the strength of an earlier commit. The reason has to be in the commit that lands. When a commit goes through, the reason given for each finding is remembered, and when the same change is stopped again, after a reset or an amend, the "Test changes:" lines it prints come with those reasons filled in, ready to paste.
- A commit stopped for some of its findings no longer has the others remembered. Before, a first try that explained one test and a second that explained another went through, with neither message explaining both.
- `slopbouncer stats` counts "Reason offered from memory" in place of "Already explained". In `--json` the key is `reason_offered_from_memory`. A memory file from an earlier version kept no reasons, so it has none to offer.
- `slopbouncer install` adds its line only to a `commit-msg` hook run by `sh`, `bash`, `zsh` or `dash`. A hook in another language, or with no `#!` line, is left unchanged; install prints the line to add by hand and exits with 2. Before, it put a shell line into a Python or Node hook, which then failed on every commit.
- A range reads the commits in it. `main..HEAD` and `main...HEAD` both compare the commit where the two last met, their merge base, with `HEAD`. Before, `main...HEAD` failed, and `main..HEAD` compared the two tips, so a branch behind `main` reported tests added on `main` since as deleted. Two histories with no commit in common are said to have none.
- A test file moved out of the test directories, such as `test/basket_test.rb` to `lib/basket.rb`, reports each of its tests as `test_deleted`, unless the same tests are new in another test file of the change. Before, the move was not read at all.
- The range command keeps the commit hook's policy. It reads the "Test changes:" section of every commit message in the range, and a finding any of them explains is listed after the others, with ": explained: " and its reason. In `--json` an explained finding carries a `reason`. `--strict` exits with 1 only when something is unexplained, so a commit made with the hook passes the pipeline, and one made with `--no-verify` does not.
- A "Test changes:" line that names only a file, `- test/till_test.rb: the till is its own gem now`, explains every test deleted from that file, and nothing else. When every finding in a file is a deleted test, the commit hook offers that one line in place of one for each test.
- `equivalents` work for RSpec. Declare the matchers, such as `[have_selector, have_shown]`, and `expect(page).to have_selector('h1')` swapped for `expect(page).to have_shown('h1')` is not flagged. The subject and the direction must stay the same, so `to` turned into `not_to` is still flagged. Before, a declared matcher name never matched an RSpec expectation.
- A test file that does not parse, before or after the change, is reported once as `unreadable`, with the line where parsing stopped, and nothing else is said about it. Before, the part that parsed was compared as if it were the whole file, so a file cut short reported its missing assertions as removed, or missed what it could not see.
- `.slopbouncer.yml` is read as the change has it. For a range it comes from the range's last commit, and for work not yet committed from the root of the repository, wherever the command is run. Before, it was read from the directory the command ran in, so a settings file left uncommitted changed what a range reported, and running from a subdirectory found no settings at all.
- When several helper files outside the tests change in one go, every test file is read once, where before it was read again for each helper file.
- `expect_any_instance_of(Till).to receive(:charge)` counts as an expectation, so removing one is flagged as `assertion_removed`. Before, it was not counted at all.
- The README no longer mentions a pre-push stage, which Slopbouncer does not have.
- The scenarios run on Ruby 4.0 as well as 3.2, 3.3 and 3.4.
- `slopbouncer install claude-code` denies more ways round the hook: `--no-verify` or `-n` later in a `git commit` command, as in `git commit -m "x" --no-verify`, and any git command naming `core.hooksPath`, as in `git -c core.hooksPath=/dev/null commit`. Before, only the flag straight after `git commit` was denied. The README says what the rules still miss, such as `git -C . commit -n`, and that the pipeline command is the backstop.

## 0.5.0 - 2026-11-27

- The allowance for a change that only rewords tests is gone. In 0.4.0, when a change touched nothing but tests, an assertion swapped one for one for another kind was taken to be reworded: the commit hook let the commit through, the turn-end hook let the agent finish, and a terminal showed one line, "Test refactor: 23 assertions reworded in 6 files, no other code changed." So `assert_equal 5, total` changed to `assert true`, committed with only the test file, was not stopped. Slopbouncer cannot tell whether two different assertions make the same check, and a commit that weakens a test often changes nothing else, so every swap is now reported as `assertion_removed`, wherever the change is read.
- A swap is quiet only when the two assertions are declared under `equivalents` in `.slopbouncer.yml` and their arguments are the same. Declaring them is flagged as `equivalents_changed`, so a real refactor, such as every `assert_selector` moved to a helper that wraps it, goes through with that one reason in the commit message.
- A commit stopped for a swap is told: "If these make the same check, declare them under equivalents in .slopbouncer.yml."
- At commit time `.slopbouncer.yml` is read as staged, like the tests. Before, the hook read it from the working tree, so a settings file left out of the commit could declare two assertions equivalent and quiet a finding, with no `equivalents_changed` to show for it.
- In `--json`, the finding for a swapped assertion carries `"swapped": true`. The `reworded` key is gone.

## 0.4.0 - 2026-11-17

- Slopbouncer checks commits. `slopbouncer install` sets up git's `commit-msg` hook, wherever git runs hooks from, `.git/hooks` or `core.hooksPath`. A `commit-msg` hook the repository already has gets one line, after its first.
- The hook reads only the test files as staged. A commit that weakens an existing test is stopped, with a line for each finding and the "Test changes:" lines to add to the message. A message that names each flagged test with a reason lets it through.
- Once a message has explained a finding, it is remembered in `.git/slopbouncer/explained.json`, so the same change committed again goes through quietly. A change to the assertions declared equivalent is asked about every time.
- Each commit the hook checks is logged in `.git/slopbouncer/log.jsonl`. `slopbouncer stats` counts the commits checked, stopped, explained, already explained and not checked; `--json` prints the counts as JSON.
- When the hook cannot run, it says the commit was not checked and lets it through.
- `slopbouncer install claude-code` sets up the commit hook and adds rules to `.claude/settings.json` that stop Claude Code committing with `--no-verify` or `-n`. Naming Cursor, Gemini CLI or Codex sets up the commit hook.
- The turn-end hooks are still there, and off unless asked for: `slopbouncer install claude-code --turn-end`.
- Two tests with the same name in one file are told apart. Before, a change anywhere in such a file reported the first test's assertions as removed.
- A test that was only reformatted is not flagged. Assertions are compared by what they parse to, so quote style, white space and line breaks, parentheses round arguments, a block's braces against `do` and `end`, and a trailing comma no longer count as a change.
- At a terminal, more than 30 findings are shown as a count of each rule in each file. `--all` lists every finding. Piped output and `--json` are complete as before.
- A coding agent is told about the first 20 findings, how many more there are and how to list them all.
- `--help` and `-h` print how to use the command. `--version` and `-v` print the version.
- Run outside a git repository, the command says so in one line. Any other git failure is reported as git's first line of error.
- It runs on Ruby 3.2 and later. Before, it asked for Ruby 3.4.
- Its reports say tests look weaker, where they said tests got weaker. A finding is something to look at, and the tool cannot tell whether the change was intended.
- An edited assertion is named by the side that changed. `expected_value_changed` is now only for what an assertion expects. When the thing it checks is edited, that is `subject_changed`. When Slopbouncer cannot tell the sides apart, as with a helper of your own or an assertion's message, that is `assertion_changed`. Before, all three were reported as `expected_value_changed`.
- A project can declare assertions that make the same check under `equivalents` in `.slopbouncer.yml`. One replaced by an equivalent with the same arguments is not flagged. A change to the declarations is flagged as `equivalents_changed`.
- A coding agent's hook sends the agent back only for findings it has not been shown for the work in hand, and lets it finish when nothing is new. It forgets a finding once it goes, and forgets everything when HEAD moves. The command run by hand, the pre-push stage and `--json` still report everything.
- When a change touches nothing but tests, assertions written another way, one for one, are shown at a terminal and to an agent as one line: "Test refactor: 23 assertions reworded in 6 files, no other code changed." `--all`, piped output and `--json` list them. Anything that could be a weaker test is still reported in full, and an agent is not sent back for the line alone.
- A method defined in the tests that changed, and that tests assert through, is reported once as `helper_changed`, with how many tests depend on it. Slopbouncer cannot judge such a change and asks for it to be looked at.

## 0.3.0 - 2026-11-12

- At a terminal the report is grouped by file, with each rule in colour and a count at the end. Sent to a file or another program it stays one plain line for each finding.
- `--color` gives the terminal layout wherever the output goes. `NO_COLOR` keeps the layout and leaves the colour out.
- At a terminal, the command says when no tests got weaker.

## 0.2.0 - 2026-11-12

- Reads RSpec: expectations with their matchers, one-line specs with no name, `:skip` and `:pending` beside a name, `should` and `should_not`, groups with two descriptions, and shared examples.
- A `before`, `after` or `around` hook that makes an assertion is read as a test of its own, and the tests it covers are not reported as asserting nothing.

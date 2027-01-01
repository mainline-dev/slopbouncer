# Slopbouncer

[![Gem version](https://img.shields.io/gem/v/slopbouncer)](https://rubygems.org/gems/slopbouncer)
[![Test](https://github.com/mainline-dev/slopbouncer/actions/workflows/test.yml/badge.svg)](https://github.com/mainline-dev/slopbouncer/actions/workflows/test.yml)

A commit hook that catches weakened Ruby and Python tests, whoever weakened them.

A coding agent's job is to make the checks pass. One way is to weaken the check. When a commit weakens an existing test, Slopbouncer stops it until the commit message says which behaviour changed and why. It reads code and never runs it, so it takes a fraction of a second.

It is a tripwire. It stops a commit only for a test that checks less: an assertion removed, a test deleted, skipped or left asserting nothing. A test that checks something different, because a value it expects or the thing it checks was edited, is noted in a line and stops nothing.

Status: in development. It reads Ruby tests: Minitest, as `it` blocks or `test_` methods, and RSpec. It reads Python tests: pytest and unittest. Python is new. It has been run over the history of public projects and not yet inside one, so see [Python](#python) for what it reads and what it still gets wrong.

## Setting it up

It needs Ruby 3.2 or later and git. A Python project needs nothing more: Slopbouncer reads Python with a parser of its own and never calls Python, so it does not matter whether the machine that commits has Python, or which one.

```shell
gem install slopbouncer
```

From the root of your repository:

```shell
slopbouncer install
```

This sets up git's `commit-msg` hook, so every commit is checked, whoever or whatever makes it. It goes wherever git runs hooks from, `.git/hooks` or the directory `core.hooksPath` names, as Husky and Lefthook set. If the repository already has a `commit-msg` hook run by `sh`, `bash`, `zsh` or `dash`, Slopbouncer adds one line to it, after its first, and the rest of the hook runs as before. A hook in any other language, or with no `#!` line, is left as it is: install prints the shell line for you to have the hook run, with the message file as its argument, and exits with 2. Running it again changes nothing.

Name your coding agent to set it up for that agent too:

| Agent | Command | What it adds |
|---|---|---|
| Claude Code | `slopbouncer install claude-code` | The commit hook, and rules in `.claude/settings.json` that stop Claude Code committing with `--no-verify` |
| Cursor | `slopbouncer install cursor` | The commit hook |
| Gemini CLI | `slopbouncer install gemini` | The commit hook |
| Codex | `slopbouncer install codex` | The commit hook |

For Claude Code, `--local` writes the rules to `.claude/settings.local.json` instead, which keeps them out of the settings your team shares.

In Claude Code, a plugin can do the setup for you:

```shell
claude plugin marketplace add mainline-dev/plugins
claude plugin install slopbouncer@mainline-dev
```

Then run `/slopbouncer:setup` in your repository. It asks before it installs the gem, and offers the turn-end hook.

The hook needs the `slopbouncer` command on the `PATH` of whatever commits. When it cannot run, because the command is not there, its settings file cannot be read, or git fails, it says so and lets the commit through, with "This commit was not checked." A broken setup never stops anyone committing.

## When it stops a commit

It reads only what the commit will hold: the test files and `.slopbouncer.yml` as staged, whatever else is in the working tree. A commit that changes no tests, or only adds them, goes through without a word. One that only makes a test check something different goes through with a note (see [What stops and what is only noted](#what-stops-and-what-is-only-noted)). One that makes an existing test check less is stopped, with a line for each finding and the lines to add to the commit message:

```
Slopbouncer: this commit looks to weaken 1 existing test.

test/basket_test.rb: Basket adds up: assertion_removed: assert_equal 2, size

Put each test back, or add this to the commit message, with a reason on each line:

Test changes:
- test/basket_test.rb: Basket adds up: 
```

Fill in a reason after each test and commit again:

```
Make the basket simpler

Test changes:
- test/basket_test.rb: Basket adds up: size moved to its own test
```

A test file deleted whole, or any tests deleted from a file, can be explained in one line that names only the file:

```
Test changes:
- test/till_test.rb: the till is its own gem now
```

That line explains the deleted tests in that file and nothing else. When every finding in a file is a deleted test, the hook offers that one line in place of a line for each test.

A test named with no reason does not count. The reason has to be in the commit that lands. When a commit goes through, Slopbouncer remembers the reason given for each finding, and if the same change is stopped again, after a reset or an amend, the "Test changes:" lines it prints come with those reasons filled in, ready to paste into the message. A change to the assertions declared equivalent never comes filled in. The memory is `.git/slopbouncer/explained.json`, in the git directory, and is never committed.

An assertion swapped for one that is given less, such as `assert_equal 5, total` for `assert total`, or for one about something else, such as `assert true`, is reported as removed, and the commit is stopped like any other, whether or not it changes anything besides tests. When a commit is stopped for a swap, the message adds one line: "If these make the same check, declare them under equivalents in .slopbouncer.yml." See [Moving tests from one assertion to another](#moving-tests-from-one-assertion-to-another).

A commit that nothing stops, but whose tests check something different, goes through and is told so:

```
Slopbouncer:
1 test checks something different. This does not stop the commit, and needs no reason:

test/refund_test.rb: Refund refunds part of an order: expected_value_changed: 100 → 90
```

A commit that is stopped is shown its notes after the lines to add, under "These do not stop the commit, and need no reason". At most ten notes are listed, with a count of the rest.

## How often it stops a commit

Every commit the hook checks is logged in `.git/slopbouncer/log.jsonl`. After a week or so, see how often it stopped one, how often a reason was given, and how often a stopped commit was offered a reason from memory:

```shell
slopbouncer stats
```

```
Commits checked: 214
Stopped: 9
Findings: 31
Noted, without stopping: 58
Explained in the commit message: 17
Reason offered from memory: 6
Not checked, because Slopbouncer could not run: 0
```

Findings counts what could stop a commit, and the line after it what was only noted. `--json` prints the same counts as JSON.

## Getting round it

`git commit --no-verify`, or `-n`, skips every hook, this one included, and `git -c core.hooksPath=...` can point git at no hooks at all. A person can choose to do that. To stop Claude Code doing it, `slopbouncer install claude-code` adds these rules to `.claude/settings.json`, and you can add them by hand:

```json
{
  "permissions": {
    "deny": [
      "Bash(git commit --no-verify:*)",
      "Bash(git commit -n:*)",
      "Bash(git commit * --no-verify*)",
      "Bash(git commit * -n*)",
      "Bash(git *core.hooksPath*)"
    ]
  }
}
```

They deny `--no-verify` or `-n` anywhere in a command that starts `git commit`, including inside a longer command joined with `&&` or `;`, and any git command that names `core.hooksPath`. Claude Code matches a rule against the command as written, so they do not catch every spelling: `git -C . commit -n`, a flag bundled as `-an`, git called by its full path or through `sh -c`. Claude Code's own documentation says such rules are not a security boundary. A commit message containing ` -n` is denied too, and can be reworded.

So keep running the plain command in a pipeline as the backstop (see below). It reads every commit, however it was made.

## Turn-end hooks for coding agents

Slopbouncer can also check an agent's work each time the agent is about to finish, before anything is committed. This is off unless you set it up:

```shell
slopbouncer install claude-code --turn-end
```

| Agent | Command | What it adds |
|---|---|---|
| Claude Code | `slopbouncer install claude-code --turn-end` | A `Stop` hook in `.claude/settings.json` |
| Cursor | `slopbouncer install cursor --turn-end` | A `stop` hook in `.cursor/hooks.json` |
| Gemini CLI | `slopbouncer install gemini --turn-end` | An `AfterAgent` hook in `.gemini/settings.json` |
| Codex | `slopbouncer install codex --turn-end` | A `Stop` hook in `.codex/hooks.json` |

It adds one hook and keeps everything else in the file. Running it again changes nothing. For Claude Code, `--local` writes to `.claude/settings.local.json`.

When the agent is about to finish and has weakened an existing test, it is sent back once and told which tests (the first 20, and how to list the rest), with two ways to answer: put the test back and make the code pass it, or leave the change and tell the person which behaviour changed. The second time it is let finish, so its reasons are on the record for the person to read.

The hook checks the work the agent has not committed. If your agent commits as it goes, edit the hook's command to name the commit its work started from, such as `origin/main`, in place of `HEAD`.

Codex skips a new hook until you have trusted it: after installing, open `/hooks` in Codex and review it.

Claude Code is the one this has been run under. The Cursor, Gemini CLI and Codex hooks are written to those agents' published hook contracts and tested against them, and have not yet been run inside the agents themselves. If one misbehaves, please open an issue.

The agent is sent back only for what stops. A change that only makes tests check something different lets it finish, and nothing is said. This is what the turn-end hook printed for an agent that had removed an assertion from one test and edited the value another expects:

```
Slopbouncer: this change looks to weaken 1 existing test.

test/checkout_test.rb: Checkout lets a guest pay: assertion_removed: assert_equal 'paid', order.status

For each one, do one of two things before you finish:
1. Put the test back as it was, and make the code pass it.
2. Leave the change, and tell the person which behaviour changed and why the test had to change with it.

1 test checks something different. You are not asked about these:

test/refund_test.rb: Refund refunds part of an order: expected_value_changed: 100 → 90
```

The turn-end hook remembers what it has shown the agent for the work in hand, and sends it back only for findings it has not been shown. When nothing is new it lets the agent finish and says nothing. A finding that is put right and later brought back is shown again, and once HEAD moves, as it does on a commit, the memory starts empty. It keeps this in `slopbouncer-explained.json` in the git directory, never in the working tree. A change to the assertions declared equivalent is shown on every stop. The command run by hand and `--json` never use this memory and always report everything.

## What it flags

| Rule | When | Stops a commit |
|---|---|---|
| `assertion_removed` | An assertion is gone from a test that still exists, or was swapped for one that is given less or is about something else | yes |
| `test_deleted` | A test, or its whole file, was deleted, or the file was moved out of the test directories, where its tests no longer run | yes |
| `skip_added` | A test was marked to be skipped or pending, or given one more way to be skipped: another skip, a wider condition, or an `if` wrapped round it. A skip taken away is never flagged | yes |
| `no_assertions` | A test the change touched asserts nothing | yes |
| `unreadable` | A test file does not parse after the change, so it could not be checked. Reported once for the file, with the line where parsing stopped. A change that makes a broken file parse again is read as adding its tests | yes |
| `equivalents_changed` | The assertions declared equivalent in `.slopbouncer.yml` changed, naming each group added or removed | always |
| `stops_changed` | What stops a commit was changed in `.slopbouncer.yml`, naming each rule that now stops and each that no longer does | always |
| `expected_value_changed` | The value an assertion expects was edited | no |
| `subject_changed` | The thing an assertion checks was edited, so the test now checks something else | no |
| `assertion_changed` | An assertion was turned into another kind that is about the same thing and is given as much, or an argument was edited in an assertion Slopbouncer cannot read sides into, such as a helper of your own, or the message an assertion shows when it fails | no |
| `helper_changed` | A method or function defined in the tests changed, and tests assert through it. Reported once, with how many tests depend on it | no |

## What stops and what is only noted

A finding is a stop or a note by its rule. A stop means a test checks less, or was not checked at all. A note means a test checks something different, which nearly always follows a change that was meant. Measured on commits from public Ruby projects, stopping for every finding stopped about one commit in four that touched a test, and fewer than half of those had a test that checked less. So:

- The commit hook stops a commit only for stops, and asks for a reason only for them. Notes are listed, marked as not stopping the commit.
- The turn-end hook sends an agent back only for stops.
- `--strict` fails only on a stop that no commit message explains.
- The plain command lists everything: stops first, then notes.

An assertion turned into another kind is on one side of the line or the other by what can be read from it. It is `assertion_changed`, a note, when the test has a new assertion that is about everything the old one was about and is given at least as many arguments: `refute_empty items` turned into `assert_equal [2, 3], items`, `expect(total).to eq(5)` into `expect(total).not_to eq(5)`, or `assert e.args[0] == "x"` into `assert e.msg == e.args[0] == "x"`. It is `assertion_removed`, a stop, when the new one is given fewer arguments, as `assert_equal 5, total` turned into `assert total` is, when it is about something else, when there is no new one, or when the old one is an assertion Slopbouncer cannot read sides into, such as a helper of your own. Each new assertion stands in for one old one, so two assertions about one thing turned into one leave one removed. Slopbouncer cannot tell a stricter check from a looser one given the same things, so `assert_equal 5, total` turned into `assert_in_delta 5, total, 1` is a note.

To stop for a rule that only notes, or only note one that stops, name it in `.slopbouncer.yml`:

```yaml
stops:
  - expected_value_changed
notes:
  - skip_added
```

`equivalents_changed` and `stops_changed` always stop, whatever is named. A change to `stops` or `notes` is a stop of its own, `stops_changed`, in the same change, so it cannot quietly loosen what is stopped. To have every rule stop, as before this version, name the four that only note:

```yaml
stops:
  - expected_value_changed
  - subject_changed
  - assertion_changed
  - helper_changed
```

An assertion swapped for another kind about the same thing was `assertion_removed` before this version and is `assertion_changed` now, so with those four lines it still stops.

## What it leaves alone

- New tests added with new code.
- Tests that gained assertions.
- A test that was reworded, moved to another file, or both, with its checks unchanged.
- A Python test rewritten without changing what it checks, as a formatter, a tool that modernises old Python, or a move from unittest to pytest rewrites it (see [Python](#python)).
- Files that are not tests.

## Moving tests from one assertion to another

Slopbouncer cannot tell whether two different assertions make the same check. One swapped for another is reported as `assertion_changed`, a note, when it can see the new one is about the same thing and is given as much, and as `assertion_removed`, a stop, when it cannot, as with helpers of your own, at commit time, at the end of an agent's turn and in the plain command. A change that touches only tests is read the same way as any other.

When you move tests to a helper that makes the same check, declare the pair equivalent in the same commit:

```yaml
equivalents:
  - [assert_selector, assert_shown]
```

For RSpec, declare the matchers:

```yaml
equivalents:
  - [have_selector, have_shown]
```

Then `expect(page).to have_selector('h1')` swapped for `expect(page).to have_shown('h1')` is not flagged. The expectation must stay about the same thing and keep its direction: `to` turned into `not_to` is flagged whatever is declared.

A test that swaps one for the other with the same arguments is then not flagged, however many files the change covers. The declaration is flagged, once, as `equivalents_changed`, so the commit goes through with one reason:

```
Assert through assert_shown

Test changes:
- .slopbouncer.yml: equivalent assertions: assert_shown wraps assert_selector
```

## Running it yourself and in a pipeline

Anyone can get round a hook with `--no-verify`, so keep running the plain command where a person will see it. In a pipeline, or before a push, it is the backstop to the hook.

Run it from the root of the repository you want checked:

```shell
slopbouncer main..HEAD
```

The argument is a range of commits, written `main..HEAD` or `main...HEAD`; both mean the same. Slopbouncer compares the commit where the two last met, their merge base, with the second, so it reads only the commits on `HEAD` that `main` lacks. Work merged to `main` since the branch began, such as a teammate's new test, is not taken for the branch deleting it. Give one commit instead, such as `HEAD` or `origin/main`, and it checks everything since the branch left it, committed or not, from the same merge base. At a terminal it lays the findings out by file, with each rule in colour:

```
test/basket_test.rb
  Basket applies a voucher
    skip_added  marked to be skipped

test/checkout_test.rb
  Checkout lets a guest pay
    assertion_removed  assert_equal "paid", order.status

2 tests look weaker in 2 files

These check something different, which stops nothing:

test/refund_test.rb
  Refund refunds part of an order
    expected_value_changed  100 → 90

1 test checks something different in 1 file
```

When its output goes to a file or another program, it prints one plain line for each finding, what stops first, and each note marked as one:

```
test/basket_test.rb: Basket applies a voucher: skip_added: marked to be skipped
test/checkout_test.rb: Checkout lets a guest pay: assertion_removed: assert_equal "paid", order.status
note: test/refund_test.rb: Refund refunds part of an order: expected_value_changed: 100 → 90
```

The range command keeps the commit hook's policy. A finding is explained when the "Test changes:" section of any commit message in the range names it with a reason, as the hook asks, so a commit made with the hook passes the pipeline too, and one made with `--no-verify` does not. Explained findings are listed after the others, each with its reason:

```
test/basket_test.rb: Basket adds up: assertion_removed: assert_equal 2, size: explained: size has its own test
```

In `--json` every finding carries a `kind`, `stop` or `note`, and an explained finding carries a `reason`; the findings come in the order they were found. `--strict` fails only on a stop that nothing explains. Given one commit instead of a range, it reads the messages of the commits since then; work not yet committed has no message, so nothing in it is explained.

| Option | What it does |
|---|---|
| `--json` | Prints the findings as JSON |
| `--strict` | Exits with 1 when a finding that stops is one no commit message in the range explains. Notes never fail it |
| `--all` | At a terminal, lists every finding. Without it, more than 30 findings are shown as a count of each rule in each file |
| `--color` | Uses the terminal layout, in colour, wherever the output goes. For a script whose own output a person reads |
| `--agent=NAME` | Runs as that coding agent's turn-end hook (see above) |
| `--help`, `-h` | Prints how to use it |
| `--version`, `-v` | Prints the version |

Setting `NO_COLOR` keeps the terminal layout and leaves the colour out. Without `--strict` it exits with 0 whatever it finds: it flags for review and does not block. It exits with 2 when it is given nothing to compare.

## With pre-commit, or as a GitHub Action

If your project installs its hooks with [pre-commit](https://pre-commit.com), as many Python projects do, name this repository in `.pre-commit-config.yaml` and pre-commit installs the gem for you. It needs Ruby 3.2 or later on the machine, and nothing else.

```yaml
default_install_hook_types: [pre-commit, commit-msg]
repos:
  - repo: https://github.com/mainline-dev/slopbouncer
    rev: v0.8.1
    hooks:
      - id: slopbouncer
```

Give `rev` the version you want, 0.7.0 or later, then run `pre-commit install`. It is the same commit hook: a commit that makes a test check less is stopped until its message gives the reason under `Test changes:`.

In a GitHub workflow, the action runs the plain command on a pull request's commits, against the branch it is for, or on a push's commits, against what was there before it. It does not fail the job. When a test checks less and no commit message in that range says why, it puts a warning on the run and lists each finding in the job's summary, where a reviewer will see it. A pipeline is told; it is the commit hook that asks for the reason. Check the whole history out, so the commits it compares are there:

```yaml
- uses: actions/checkout@v5
  with:
    fetch-depth: 0
- uses: mainline-dev/slopbouncer@v0.8.1
```

It takes four settings, all optional: `range` (the commits to check, such as `origin/main..HEAD`), `strict` (`true` to fail the job for a test that checks less with no reason given), `version` (of the gem, the latest when left out) and `setup-ruby` (`false` when the job already has Ruby 3.2 or later). Think before turning `strict` on: measured on public projects, about one stop in six in Ruby and one in eleven in Python is on a test that did not change, and a reason can only be given in a commit message.

## RSpec

An expectation is read whole: its subject, its direction and its matcher. For a plain matcher such as `eq(5)` an edited value shows as `5 → 6`. For a matcher built from several calls, such as `change { total }.by(1)`, the whole matcher is shown before and after.

- A spec with no name, such as `it { is_expected.to be_valid }`, is known by its body.
- `:skip`, `:pending`, `skip: 'reason'` and `pending: 'reason'` beside a spec's or a group's name count as skipping it.
- Skips are counted, for Minitest and RSpec alike. A test that already had one `skip` and gains another is `skip_added`, and so is one newly under an `if` or `unless`, such as `if RUBY_VERSION >= '3.2'` wrapped round it or `unless windows?` hung on its end. A skip or a guard taken away is never flagged.
- A `before`, `after` or `around` hook that makes an expectation is read as a test of its own, named after its group. The specs in that group are not reported as asserting nothing.
- `should` and `should_not` are read as expectations too.

## Python

Python tests are read by the same rules as Ruby tests, and the commit hook, the turn-end hook, the plain command, the reasons in commit messages and `.slopbouncer.yml` work on them the same way. A commit that changes Ruby and Python test files reports both.

### Which files, and which tests

A Python test file is one named the way pytest and unittest look for tests, `test_basket.py`, `basket_test.py`, `basket_tests.py` or Django's `tests.py`, or any `.py` file under a `tests` or `test` directory. `conftest.py` is never a test file. It holds fixtures and helpers, and so does any file beside the tests that holds no test: deleting one deletes no test, and a change to a function in one is read as a change to a helper (below).

A test is a function whose name starts with `test`, at the top of a file or in a class, `async` or not. A test in a class is named with its class, as `TestBasket test_total`. Any class counts, so a `unittest.TestCase`, a subclass of your own base test case and a plain pytest class are read alike.

### What counts as an assertion

- An `assert` statement of any shape. `assert basket.total == 5` checks `basket.total` and expects `5`. Which side is expected is told from the values: the one written out as a constant, such as a number, a string, `None`, a list of those, a `NAME_IN_CAPITALS` or `pytest.approx(0.3)`, or else the one on the right. For `in`, the value looked for is the one expected. `assert paid and sent` is two checks.
- unittest's `self.assert...` methods and `self.fail`, under their old names too. Each is read as the comparison it makes, so `self.assertEqual(total, 5)`, `self.assertEquals(total, 5)`, nose's `eq_(total, 5)` and `assert total == 5` are one check, and a test moved from one to another is not flagged.
- `pytest.raises`, `pytest.warns`, `pytest.deprecated_call`, `pytest.fail`, and `assertRaises` and its family, as a `with` block or a call. What must raise is expected, and what the block runs is the thing checked, so `with pytest.raises(Declined): basket.pay(card)` and `self.assertRaises(Declined, basket.pay, card)` are one check. An assertion written inside the block is read on its own and is not part of what the block runs. `pytest.raises(Declined, match="no funds")` is two checks: that it raises, and what its message matches. `raise AssertionError` and `assert False` fail a test as `pytest.fail` does.
- mock's `assert_called_once_with` and the rest: the mock is the thing checked and the arguments are what is expected.
- Any other call whose name starts with `assert`: numpy's and pandas' testing helpers, Django's `assertContains` and `assertRedirects`, your own `assert_paid`. One named for being equal or close, such as `assert_allclose` or `assertQuerySetEqual`, compares its first two arguments.
- A chain from `expect(...)` or `assert_that(...)`, as Playwright's `expect(page).to_have_title("Basket")`.
- A call that is a whole statement, or what a `with` block is given, and whose name starts with `check`, `verify`, `expect`, `raises` or `warns`, as `check_total(basket, 5)` and `with expect_warnings(...)`, or is `does_not_raise`. So are pytester's `fnmatch_lines` and its like, and the short names SQLAlchemy's tests use, `is_`, `in_`, `is_true`.
- A call to a function in the same file that itself makes assertions. Such a function is a helper the tests check through, and needs no naming in `.slopbouncer.yml`.
- A function you name under `assertions` in `.slopbouncer.yml`, by the name it is called by.

The message an assertion shows when it fails, `assert total == 5, "adds up"` or `msg=`, is not part of what it checks. Editing it is not flagged, where for Ruby it is `assertion_changed`.

A name an assertion is given whole is read as what the test set it to. Python tests often set `result` and `expected` and then assert on the two names, as in `tm.assert_frame_equal(result, expected)`, so an edit to the line that sets `expected` is `expected_value_changed`, and one to the line that sets `result` is `subject_changed`, each shown as the value before and after. A name the test sets more than once is read as it was last set before the assertion. A line that only sets up something the assertion goes on to ask about, as `basket = Basket(2, 3)` does for `assert basket.total == 5`, is set-up, and a change to it is not flagged.

### Skipping

`skip_added` is reported for a decorator whose name starts with `skip`, or is `xfail` or `expectedFailure`, on a test or on its class: `@pytest.mark.skip`, `@pytest.mark.skipif(...)`, `@pytest.mark.xfail`, `@unittest.skip`, `@unittest.skipIf`, `@unittest.skipUnless`, `@unittest.expectedFailure`, Django's `@skipUnlessDBFeature`. It is reported for `pytest.skip()`, `pytest.xfail()`, `pytest.importorskip()` and `self.skipTest()` in a test's body, for `raise SkipTest`, and for `pytestmark = pytest.mark.skip(...)` set for a whole file or class. A test renamed so that it no longer starts with `test`, or commented out, is `test_deleted`.

Skips are counted, so a test that was already skipped on one condition and is given another is reported too: a second `skipif` decorator, a condition widened with `or`, one more `pytest.importorskip()`, `pytest.skip()` or `raise SkipTest` at the top of its file, or an `if` wrapped round the test, such as `if sys.version_info >= (3, 8):`. A test with fewer ways to be skipped than before is never flagged, and nor is one whose condition changed without gaining an `or`.

### Parametrized tests and tables

Each row a test is parametrized with is read as a check of its own. A row removed is `assertion_removed`, shown as `parametrize items, expected: ((), 0)`. A value edited in a row is `expected_value_changed` when its column's name says it is what to expect, such as `expected`, `result` or `error`, or when it is the last column and no name says so, and `subject_changed` otherwise. Rows added, reordered or given ids are not flagged, and nor is a column renamed. A row marked `pytest.mark.skip` or `xfail` counts as removed. Rows kept in a list at the top of the file, as in `@pytest.mark.parametrize("items, expected", TOTALS)`, are read from that list. Rows that are worked out when the tests run are read as one value, flagged as `assertion_changed` when its code changes. Rows given to a whole class are reported once, under `TestBasket parametrize`.

A `for` loop over rows written out in the test, or kept in a list or dictionary the test or the file names, is read the same way when the loop makes an assertion, as unittest tests do with `subTest`. A table of more than 200 rows is not read row by row.

### Helpers and fixtures

A function defined among the tests that changed is reported once as `helper_changed` when tests assert through it: when an assertion calls it, as in `assert paid(order)`, or when it is a fixture an assertion takes what it expects from, as `total` is in `assert basket.total == total`. A fixture that only sets up the thing a test checks, as `basket` does there, is set-up, and a change to it is not flagged. A helper whose own assertion is only written another way is not flagged, and nor is a change to `__init__` or another method Python calls itself.

### The same test written another way

These are read as the same code, so none of them is flagged:

- White space, line breaks, comments, a test's docstring, brackets round an expression, a trailing comma, and the imports at the top of the file.
- A string's quotes and its `u`, `r` or `f` prefix, strings written side by side or joined with `+`, and a number's underscores, letter case and trailing `L`.
- A string filled in with `%s`, with `.format()` or as an f-string. `"gift".encode("utf-8")` and `b"gift"`. `dict()` and `{}`, `set([2, 3])` and `{2, 3}`, `list(...)`, `set(...)` or `dict(...)` round a generator and the comprehension that makes the same thing, `str("gift")`, `u("gift")` and `"gift"`, `IOError` and `OSError`, `super(Basket, self)` and `super()`, `raise Declined()` and `raise Declined`, `datetime.timezone.utc` and `datetime.UTC`.
- Type hints on a variable, a parameter or a return value.
- `total == 5` and `5 == total`. `not total == 5` and `total != 5`. `== None` and `is None`. `type(total) == int` and `type(total) is int`. `key in prices.keys()` and `key in prices`.
- `self.basket` and `basket`, and `await basket.total()` and `basket.total()`, so a test moved into a class or made `async` reads the same.
- A name an import gives another name to, as `B` after `from shop import Basket as B`.
- A variable of the test renamed, pulled out of an assertion or put back in line: `assert till.charge(5).ok` and `charged = till.charge(5)` followed by `assert charged.ok` are one check. A variable is followed through what it was set to, by `=`, by `with ... as` or by a `for` loop, so one given something else to hold is still flagged.

A test that is renamed, moved into or out of a class, or moved to another file is followed by its body, read this way.

### Files that do not parse, and old Python

A test file that does not parse after the change is `unreadable`, reported once with the line, as for Ruby. A file beside the tests that is not named for tests and held none before, such as one kept as broken Python on purpose, is not reported.

The parser reads Python 3 up to 3.14 and Python 2: `print "total"`, `except Declined, error`, backticks, `<>`, `0777` and `ur"..."`. So an old test file, or an old commit, is read and not reported as broken. It is more forgiving than Python itself and does not check that a file would compile.

### Why it does not use Python to read Python

Slopbouncer is a Ruby gem, and the hook has to give the same answer wherever a commit is made. Calling the machine's own `python3` would make that depend on Python being on the `PATH` of whatever commits, and on its version: a file using `match` cannot be parsed by Python 3.9, and a Python 2 file cannot be parsed by any Python 3. A compiled parser would make `gem install` need a compiler. So the parser is written in Ruby and comes in the gem. It was checked against Python's own `ast` module over 11,670 Python files from fifteen public projects, CPython's own library and tests among them: it parsed every file Python 3.13 parsed, and found the same tests in each, with the same number of assertions, calls, names and comparisons in every test, apart from tests that use a `match` or `type` statement, which it reads in its own way. The 6,776 test files among them, holding 131,404 tests, were all read for their assertions without a fault.

### What it gets wrong in Python

- A test file is tokenised and parsed in Ruby, which is slower than Ruby's own parser reading Ruby. A commit that changes a few test files of ordinary size takes about as long as it does for Ruby. One that changes hundreds, or files of many thousands of lines, takes seconds. So does one that changes a helper outside the test files whose name hundreds of test files mention, since each of those is read to count the tests that assert through it.
- A helper defined in another file, such as a base class's `check_html`, is only known to assert when its name starts with `assert`, `check`, `verify`, `expect`, `raises` or `warns`, or you name it in `.slopbouncer.yml`. A test that asserts only through other helpers looks like a test with no assertions, and is reported as `no_assertions` when it is touched.
- A test that asserts nothing on purpose, because it only has to run without raising, is reported as `no_assertions` when a change touches a call it makes or a `with` block it opens. A change to a line that only sets a variable is not counted as touching it, where for Ruby any change to the test is.
- A test that is renamed and has most of its lines changed in one commit reads as one test deleted and another added.
- Tests changed to take a fixture in place of a variable they set up themselves, as `c = app.test_client()` gives way to a `client` argument, are reported as `subject_changed`: Slopbouncer cannot know that the fixture gives the test the same thing.
- Assertions in `setUp`, `tearDown` or a fixture are not read as belonging to the tests they run round.
- Which side of a comparison is expected is a guess when neither side is a constant.
- A known assertion with a keyword added that loosens it, such as `check_dtype=False`, is `assertion_changed`, a note: it is about the same thing and is given more.
- `pytestmark` that parametrizes, `pytest_generate_tests`, and rows built by a function are not read row by row.
- Only functions whose names start with `test` are tests. A project that has told pytest to collect other names is not read that way.

## Your own assertion helpers

Slopbouncer counts calls such as `assert_equal`, `refute_nil`, `must_equal` and `expect` as assertions. If your tests assert through helpers of your own, name them in `.slopbouncer.yml` at the root of your repository:

```yaml
assertions:
  - sees_total
  - is_refused
```

A test that only calls helpers Slopbouncer has not been told about looks like a test with no assertions.

In Python a helper is named by the name it is called by: `sees_total` covers `sees_total(basket, 5)` and `self.sees_total(5)`. Many Python helpers need no naming (see [Python](#python)).

The file is read as the change has it, like the tests: as staged at commit time, from the last commit of a range, and from the root of the working tree for work not yet committed, wherever in the repository the command runs. A settings file left uncommitted does not change what a range reports.

When two assertions make the same check, as a framework's assertion and the helper you wrap round it might, declare them equivalent in the same file:

```yaml
equivalents:
  - [assert_selector, assert_shown]
  - [assert_no_selector, refute_shown]
```

An assertion replaced by an equivalent one with the same arguments is then not flagged. With different arguments it is flagged as an edit, as `assertion_changed`. A change to these declarations is flagged as `equivalents_changed` in the same change, so declaring them cannot quietly hide a weaker test.

## Its limits

- It catches tests that are visibly weaker. A test that looks thorough and checks nothing needs mutation testing, which is slower and runs the code. Use both: Slopbouncer on every change, mutation testing behind it.
- It cannot tell a stronger assertion from a weaker one. An assertion swapped for another kind about the same thing, given as much, is a note, whichever way the swap went. Only one given less, or about something else, is reported as removed.
- It compares what assertions parse to, so what a formatter changes is ignored: a string's quote style, white space and line breaks, parentheses round an assertion's arguments, a block's braces against `do` and `end`, a trailing comma. Anything that parses differently is still flagged, including the braces taken from round a trailing hash, as in `eq({ a: 1 })` rewritten as `eq(a: 1)`.
- It reads each test on its own. When a method defined in the tests changes and tests assert through it, as in `assert paid?(order)` or `assert_predicate order, :paid?`, it says so once as `helper_changed`, with how many tests depend on it, and leaves the judging to you: it cannot tell whether the helper checks more or less than it did. It finds those tests by the helper's name, in the helper's own file when that holds tests and in every test file when it does not. A helper reached only through another helper is not counted, and a check that lives elsewhere, such as an RSpec shared example pulled in with `it_behaves_like`, is still not followed, so a test that relies on one can look as if it asserts nothing. A change to a helper that a whole suite calls is counted without reading each file in full: git says which test files name the helper, and those are read only for the names their assertions go through.
- It cannot see intent. A test changed on purpose, because the behaviour changed, is flagged the same way as one weakened to get a build to pass.

On its first run, over the 706 commits in [Mainline](https://mainline.dev)'s history that touch a test, it flagged 210 of them. In a sample of those, every finding was a real change to a test and every one looked intended. So read a finding as "this test changed in a way worth a look".

## Working on it

```shell
bundle install
bundle exec rake
```

The tests are scenarios. Each one builds a throwaway git repository, makes a change in it, and runs the real command over that change. `PROJECT.md` holds the plan and the rules still to come.

## Releasing

Move the version on with `rake bump:patch`, `rake bump:minor` or `rake bump:major`, and commit. Then tag that commit with the same version and push the tag, as the command tells you:

```shell
git tag v0.2.0 && git push origin v0.2.0
```

GitHub runs the scenarios and publishes the gem to RubyGems. A tag that does not match the version is refused before anything is published. When RubyGems already has the version, as when a tag is moved, nothing is published and the run says so.

## Licence

MIT. See `LICENSE`.

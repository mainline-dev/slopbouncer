# frozen_string_literal: true

require_relative '../dsl/dsl'

# `slopbouncer install` sets the commit hook up, wherever git looks for hooks,
# alongside any commit-msg hook the project already has. Naming Claude Code
# also stops it committing with --no-verify, which skips every hook.
describe 'setting up the commit hook' do
  include SlopbouncerDSL

  CLAUDE = '.claude/settings.json'

  before do
    given "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n    assert_equal 2, size\n  end\nend\n"
  end

  def weaken
    stage "describe 'Basket' do\n  it 'adds up' do\n    assert_equal 5, total\n  end\nend\n"
  end

  it 'sets up a hook that stops a commit weakening a test' do
    assert_equal 0, install_the_commit_hook.status
    weaken

    assert_equal 1, commit_staged('Simpler').status
  end

  it 'changes nothing when it is already set up' do
    install_the_commit_hook
    once = commit_hook

    assert_equal 0, install_the_commit_hook.status
    assert_equal once, commit_hook
  end

  it 'adds one line to a commit-msg hook the project already has, which still runs' do
    have_commit_hook "#!/bin/sh\ntouch ran-the-project-hook\n"

    install_the_commit_hook
    install_the_commit_hook
    stage 'lib/basket.rb' => "class Basket\nend\n"

    assert_equal 0, commit_staged('Add the basket').status
    assert file_exists?('ran-the-project-hook')
    weaken

    assert_equal 1, commit_staged('Simpler').status
    assert_equal 1, commit_hook.lines.count { |line| line.include?('slopbouncer commit-msg') }
  end

  it 'leaves a commit-msg hook in another language as it was, and says the line to add by hand' do
    python = "#!/usr/bin/env python3\nopen('ran-the-project-hook', 'w').close()\n"
    have_commit_hook python

    refused = install_the_commit_hook
    stage 'lib/basket.rb' => "class Basket\nend\n"

    assert_equal 2, refused.status
    assert_includes refused.error, 'slopbouncer commit-msg "$1"'
    assert_equal python, commit_hook
    assert_equal 0, commit_staged('Add the basket').status
    assert file_exists?('ran-the-project-hook')
  end

  it 'sets up where the project keeps its hooks' do
    keep_hooks_in '.husky'

    install_the_commit_hook
    weaken

    assert file_exists?('.husky/commit-msg')
    assert_equal 1, commit_staged('Simpler').status
  end

  it 'sets up the commit hook for Claude Code, and stops it committing with --no-verify' do
    install_the_commit_hook('claude-code')
    settings = JSON.parse(file(CLAUDE))
    weaken

    assert_equal ['Bash(git commit --no-verify:*)', 'Bash(git commit -n:*)', 'Bash(git commit * --no-verify*)',
                  'Bash(git commit * -n*)', 'Bash(git *core.hooksPath*)'], settings.dig('permissions', 'deny')
    assert_nil settings.dig('hooks', 'Stop')
    assert_equal 1, commit_staged('Simpler').status
  end

  it 'keeps what Claude Code already denies, and adds nothing twice' do
    have_file CLAUDE, JSON.generate('permissions' => { 'deny' => ['Bash(rm -rf:*)', 'Bash(git commit -n:*)'] })

    install_the_commit_hook('claude-code')
    install_the_commit_hook('claude-code')

    assert_equal ['Bash(rm -rf:*)', 'Bash(git commit -n:*)', 'Bash(git commit --no-verify:*)', 'Bash(git commit * --no-verify*)',
                  'Bash(git commit * -n*)', 'Bash(git *core.hooksPath*)'],
      JSON.parse(file(CLAUDE)).dig('permissions', 'deny')
  end

  it 'sets up only the commit hook for an agent with no rule to deny --no-verify' do
    install_the_commit_hook('cursor')
    weaken

    refute file_exists?('.cursor/hooks.json')
    assert_equal 1, commit_staged('Simpler').status
  end
end

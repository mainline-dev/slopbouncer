# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'open3'
require 'tmpdir'
require 'yaml'

# Two ways to get Slopbouncer without setting it up by hand: the pre-commit
# framework, which Python projects install their hooks with, and a GitHub
# Action for a pipeline.
describe 'being installed by other tools' do
  ROOT_OF_LISTINGS = File.expand_path('../..', __dir__)

  describe 'the pre-commit framework' do
    def hook
      YAML.load_file(File.join(ROOT_OF_LISTINGS, '.pre-commit-hooks.yaml')).find { |one| one['id'] == 'slopbouncer' }
    end

    it 'offers one hook, installed as a Ruby gem from this repository' do
      assert_equal 'ruby', hook['language']
    end

    it 'runs the commit hook on the commit message, so a stop can be answered with a reason' do
      assert_equal 'slopbouncer commit-msg', hook['entry']
      assert_equal ['commit-msg'], hook['stages']
    end

    it 'says in a line what it does' do
      assert_match(/check less/, hook['description'])
    end
  end

  describe 'the GitHub Action' do
    def action
      YAML.load_file(File.join(ROOT_OF_LISTINGS, 'action.yml'))
    end

    def step(named)
      action.dig('runs', 'steps').find { |one| one['name'] == named }
    end

    # Runs the action's own checking step with a stand-in for slopbouncer,
    # and says how the step ended and what slopbouncer was asked.
    def check(env)
      Dir.mktmpdir do |dir|
        asked = File.join(dir, 'asked')
        File.write(File.join(dir, 'slopbouncer'), "#!/bin/sh\necho \"$@\" > #{asked}\nexit ${STAND_IN_ENDS_WITH:-0}\n")
        FileUtils.chmod('+x', File.join(dir, 'slopbouncer'))
        blank = { 'RANGE' => '', 'STRICT' => 'true', 'GITHUB_BASE_REF' => '', 'PUSHED_FROM' => '', 'DEFAULT_BRANCH' => 'main' }
        _, _, status = Open3.capture3(blank.merge(env).merge('PATH' => "#{dir}:#{ENV.fetch('PATH')}"), 'bash', '-c', step('Check the tests')['run'])
        [status.exitstatus, File.exist?(asked) ? File.read(asked).strip : nil]
      end
    end

    it 'is a composite action, so it runs in the job that checked the code out' do
      assert_equal 'composite', action.dig('runs', 'using')
    end

    it 'installs the gem, at a version when one is asked for' do
      assert_includes step('Install Slopbouncer')['run'], 'gem install slopbouncer'
      assert_includes step('Install Slopbouncer')['run'], 'VERSION'
    end

    it 'sets up Ruby only when asked to, so a job with its own Ruby keeps it' do
      assert_includes step('Set up Ruby')['if'], 'setup-ruby'
    end

    it 'checks the commits of a pull request against the branch it is for' do
      assert_equal [0, 'origin/main..HEAD --strict'], check('GITHUB_BASE_REF' => 'main')
    end

    it 'checks the commits just pushed, on a push' do
      assert_equal [0, 'abc123..HEAD --strict'], check('PUSHED_FROM' => 'abc123')
    end

    it 'checks a new branch against the default branch, since nothing was there before the push' do
      assert_equal [0, 'origin/trunk..HEAD --strict'], check('PUSHED_FROM' => '0' * 40, 'DEFAULT_BRANCH' => 'trunk')
    end

    it 'checks the range it is given, whatever started the job' do
      assert_equal [0, 'v1..v2 --strict'], check('RANGE' => 'v1..v2', 'GITHUB_BASE_REF' => 'main')
    end

    it 'only reports, without failing the job, when strict is turned off' do
      assert_equal [0, 'origin/main..HEAD'], check('GITHUB_BASE_REF' => 'main', 'STRICT' => 'false')
    end

    it 'fails the job when slopbouncer finds a stop that nothing explains' do
      assert_equal 1, check('GITHUB_BASE_REF' => 'main', 'STAND_IN_ENDS_WITH' => '1').first
    end
  end

  # The action is proved where it runs: this repository uses it on itself.
  describe 'this repository using its own action' do
    def job
      YAML.load_file(File.join(ROOT_OF_LISTINGS, '.github/workflows/slopbouncer.yml')).dig('jobs', 'tests-not-weakened')
    end

    it 'runs the action as it is in the commit being checked, not a released one' do
      assert_equal './', job['steps'].last['uses']
    end

    it 'checks the whole history out first, so the commits it compares are there' do
      assert_equal 0, job['steps'].first.dig('with', 'fetch-depth')
    end

    it 'runs on every push to master and every pull request' do
      triggers = YAML.load_file(File.join(ROOT_OF_LISTINGS, '.github/workflows/slopbouncer.yml'))[true]

      assert_equal %w[pull_request push], triggers.keys.sort
      assert_equal ['master'], triggers.dig('push', 'branches')
    end
  end
end

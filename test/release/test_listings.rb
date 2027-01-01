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
    # which prints one finding. Says how the step ended, what slopbouncer was
    # asked, what the step printed and what it wrote to the job's summary.
    def check(env)
      Dir.mktmpdir do |dir|
        asked = File.join(dir, 'asked')
        summary = File.join(dir, 'summary')
        File.write(File.join(dir, 'slopbouncer'),
          "#!/bin/sh\necho \"$@\" > #{asked}\necho 'test/basket_test.rb: Basket adds up: assertion_removed: assert_equal 2, size'\nexit ${STAND_IN_ENDS_WITH:-0}\n")
        FileUtils.chmod('+x', File.join(dir, 'slopbouncer'))
        blank = { 'RANGE' => '', 'STRICT' => 'false', 'GITHUB_BASE_REF' => '', 'PUSHED_FROM' => '', 'DEFAULT_BRANCH' => 'main',
                  'GITHUB_STEP_SUMMARY' => summary }
        printed, status = Open3.capture2e(blank.merge(env).merge('PATH' => "#{dir}:#{ENV.fetch('PATH')}"), 'bash', '-c', step('Check the tests')['run'])
        Run.new(status.exitstatus, File.exist?(asked) ? File.read(asked).strip.sub(/ --strict\z/, '') : nil, printed,
          File.exist?(summary) ? File.read(summary) : '')
      end
    end
    Run = Struct.new(:ended, :range, :printed, :summary)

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
      assert_equal 'origin/main..HEAD', check('GITHUB_BASE_REF' => 'main').range
    end

    it 'checks the commits just pushed, on a push' do
      assert_equal 'abc123..HEAD', check('PUSHED_FROM' => 'abc123').range
    end

    it 'checks a new branch against the default branch, since nothing was there before the push' do
      assert_equal 'origin/trunk..HEAD', check('PUSHED_FROM' => '0' * 40, 'DEFAULT_BRANCH' => 'trunk').range
    end

    it 'checks the range it is given, whatever started the job' do
      assert_equal 'v1..v2', check('RANGE' => 'v1..v2', 'GITHUB_BASE_REF' => 'main').range
    end

    # A tripwire in a pipeline tells people. It does not block them: some
    # stops are on a test that did not change, and a reason can only be given
    # in a commit message.
    it 'does not fail the job unless it is asked to be strict' do
      assert_equal 'false', action.dig('inputs', 'strict', 'default')
      assert_equal 0, check('GITHUB_BASE_REF' => 'main', 'STAND_IN_ENDS_WITH' => '1').ended
    end

    it 'warns on the run, where a person will see it, when a test checks less and nothing says why' do
      run = check('GITHUB_BASE_REF' => 'main', 'STAND_IN_ENDS_WITH' => '1')

      assert_match(/^::warning title=Slopbouncer::/, run.printed)
    end

    it 'says nothing more when every test checks as much as it did' do
      refute_includes check('GITHUB_BASE_REF' => 'main').printed, '::warning'
    end

    it 'puts what it found in the summary of the job' do
      assert_includes check('GITHUB_BASE_REF' => 'main', 'STAND_IN_ENDS_WITH' => '1').summary, 'Basket adds up: assertion_removed'
    end

    it 'fails the job, when strict, for a test that checks less with no reason given' do
      assert_equal 1, check('GITHUB_BASE_REF' => 'main', 'STRICT' => 'true', 'STAND_IN_ENDS_WITH' => '1').ended
    end

    it 'passes the job, when strict, when nothing is left unexplained' do
      assert_equal 0, check('GITHUB_BASE_REF' => 'main', 'STRICT' => 'true').ended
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

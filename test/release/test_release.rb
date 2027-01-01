# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'open3'
require 'tmpdir'
require 'yaml'
require_relative '../../lib/slopbouncer/version'

# A version tag pushed to GitHub publishes the gem to RubyGems. The workflow
# signs in as a trusted publisher, so no key is stored anywhere.
describe 'releasing the gem' do
  ROOT = File.expand_path('../..', __dir__)
  RELEASE = File.join(ROOT, '.github/workflows/release.yml')

  def workflow
    YAML.load_file(RELEASE)
  end

  def steps
    workflow.dig('jobs', 'gem', 'steps')
  end

  def position(of)
    steps.index { |step| step.values_at('run', 'uses').compact.any? { |line| line.include?(of) } }
  end

  # What the release workflow runs first, given the tag that started it.
  def check_tag(tag)
    _, error, status = Open3.capture3({ 'GITHUB_REF_NAME' => tag }, 'bundle', 'exec', 'rake', 'tag_matches_version', chdir: ROOT)
    [status.exitstatus, error]
  end

  # YAML reads a bare "on" as true.
  it 'publishes when a version tag is pushed, and at no other time' do
    assert_equal({ 'push' => { 'tags' => ['v*'] } }, workflow[true])
  end

  it 'accepts a tag that names the version being published' do
    assert_equal 0, check_tag("v#{Slopbouncer::VERSION}").first
  end

  it 'refuses a tag that names another version, and says which version the gem is' do
    status, error = check_tag('v99.0.0')

    assert_equal 1, status
    assert_includes error, Slopbouncer::VERSION
  end

  it 'checks the tag and runs the scenarios before it publishes' do
    assert_operator position('rake tag_matches_version'), :<, position('gem push')
    assert_operator position('rake test'), :<, position('gem push')
  end

  # Runs the workflow's own publishing step for a tag, with stand-ins for curl
  # and gem, so nothing reaches RubyGems. Says how the step ended, what it
  # printed and what it asked gem to do. curl's stand-in ends as the real one
  # does with --fail: 0 when the version is there, 22 when it is not, and 6
  # when RubyGems cannot be found.
  def publish(tag, curl_ends_with:)
    Dir.mktmpdir('slopbouncer-publish') do |place|
      stand_in(place, 'curl', "case \"$*\" in */slopbouncer/versions/#{tag.delete_prefix('v')}.json*) exit #{curl_ends_with} ;; esac\nexit 22")
      stand_in(place, 'gem', 'echo "$@" >> gem-was-asked')
      asked = File.join(place, 'gem-was-asked')
      environment = { 'GITHUB_REF_NAME' => tag, 'PATH' => "#{place}:#{ENV.fetch('PATH')}" }
      output, status = Open3.capture2e(environment, 'bash', '-e', '-c', steps[position('gem push')]['run'], chdir: place)
      [status.exitstatus, output, File.exist?(asked) ? File.read(asked) : '']
    end
  end

  def stand_in(place, name, script)
    file = File.join(place, name)
    File.write(file, "#!/bin/sh\n#{script}\n")
    File.chmod(0o755, file)
  end

  it 'publishes a version RubyGems does not have' do
    status, _, asked = publish('v1.2.3', curl_ends_with: 22)

    assert_equal 0, status
    assert_includes asked, 'push slopbouncer-'
  end

  it 'leaves a version RubyGems already has, and says so' do
    status, output, asked = publish('v1.2.3', curl_ends_with: 0)

    assert_equal 0, status
    assert_empty asked
    assert_includes output, '1.2.3 is already on RubyGems'
  end

  it 'still tries to publish when it cannot ask RubyGems' do
    _, _, asked = publish('v1.2.3', curl_ends_with: 6)

    assert_includes asked, 'push slopbouncer-'
  end

  it 'signs in to RubyGems as a trusted publisher, with no key stored' do
    assert_equal 'write', workflow.dig('jobs', 'gem', 'permissions', 'id-token')
    assert position('rubygems/configure-rubygems-credentials@')
    refute_includes File.read(RELEASE), 'secrets.'
  end
end

# Moving the version on is one command, so the number is never typed by hand
# and the tag to push is spelled out.
describe 'moving the version on' do
  ROOT_OF_GEM = File.expand_path('../..', __dir__)
  VERSION_FILE = 'lib/slopbouncer/version.rb'

  # A copy of the gem's rake tasks beside a version file of its own, so the
  # real version is left alone.
  before do
    @copy = Dir.mktmpdir('slopbouncer-release')
    FileUtils.mkdir_p(File.join(@copy, File.dirname(VERSION_FILE)))
    FileUtils.cp(File.join(ROOT_OF_GEM, 'Rakefile'), @copy)
    File.write(File.join(@copy, VERSION_FILE), "# frozen_string_literal: true\n\nmodule Slopbouncer\n  VERSION = '1.2.3'\nend\n")
  end

  after { FileUtils.remove_entry(@copy) }

  def rake(task, tag: nil)
    environment = { 'BUNDLE_GEMFILE' => File.join(ROOT_OF_GEM, 'Gemfile'), 'GITHUB_REF_NAME' => tag }
    output, status = Open3.capture2e(environment, 'bundle', 'exec', 'rake', task, chdir: @copy)
    [status.exitstatus, output]
  end

  def version
    File.read(File.join(@copy, VERSION_FILE))[/VERSION = '(.*)'/, 1]
  end

  it 'moves to the next patch version' do
    rake('bump:patch')

    assert_equal '1.2.4', version
  end

  it 'moves to the next minor version, starting its patches again' do
    rake('bump:minor')

    assert_equal '1.3.0', version
  end

  it 'moves to the next major version, starting the rest again' do
    rake('bump:major')

    assert_equal '2.0.0', version
  end

  it 'says which tag to push for the new version' do
    assert_includes rake('bump:minor').last, 'git tag v1.3.0'
  end

  it 'names the new version wherever the readme shows how to install it, and leaves other numbers alone' do
    File.write(File.join(@copy, 'README.md'), "    rev: v1.2.3\n- uses: mainline-dev/slopbouncer@v1.2.3\nIt needs Ruby 3.2 or later, and 1.0.0 started it.\n")

    rake('bump:minor')

    assert_equal "    rev: v1.3.0\n- uses: mainline-dev/slopbouncer@v1.3.0\nIt needs Ruby 3.2 or later, and 1.0.0 started it.\n",
                 File.read(File.join(@copy, 'README.md'))
  end

  it 'gives what was unreleased in the changelog the new version and the day' do
    File.write(File.join(@copy, 'CHANGELOG.md'), "# Changelog\n\n## Unreleased\n\n- One more thing\n\n## 1.2.3 - 2026-01-01\n")

    rake('bump:minor')

    changelog = File.read(File.join(@copy, 'CHANGELOG.md'))

    assert_match(/^## 1\.3\.0 - \d{4}-\d{2}-\d{2}\n\n- One more thing\n\n## 1\.2\.3 - 2026-01-01$/, changelog)
    refute_includes changelog, 'Unreleased'
  end

  it 'says which files it changed, so nothing is left to edit by hand' do
    File.write(File.join(@copy, 'README.md'), "    rev: v1.2.3\n")
    File.write(File.join(@copy, 'CHANGELOG.md'), "## Unreleased\n\n- One more thing\n")

    said = rake('bump:patch').last

    assert_includes said, 'README.md'
    assert_includes said, 'CHANGELOG.md'
  end

  it 'leaves a version the release accepts under that tag' do
    rake('bump:minor')

    assert_equal 0, rake('tag_matches_version', tag: 'v1.3.0').first
  end
end

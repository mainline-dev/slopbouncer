# frozen_string_literal: true

module Slopbouncer
  # Compares a test file's table of tests before and after a change and says
  # which tests got weaker. Tests that are new are never flagged. It cannot
  # tell a stronger assertion from a weaker one, so an assertion swapped for
  # another kind is reported as removed, for a person to judge.
  module Compare
    # swapped: an assertion removed from a test that gained another in its
    # place. Slopbouncer cannot tell whether the two make the same check.
    # kind: whether the finding stops a commit or is only noted (see Trip).
    Finding = Struct.new(:file, :test, :rule, :detail, :before, :after, :swapped, :kind, keyword_init: true)
    Result = Struct.new(:findings, :gone, :fresh, keyword_init: true)

    # A reworded test is the same test: one that has gone is taken to be a
    # new one when at least this share of their body lines are the same.
    SAME_TEST = 0.5

    # What an edited argument is called, by the side of the assertion it is
    # on. An argument on no side the reader knows makes assertion_changed.
    EDITED = { expected: 'expected_value_changed', subject: 'subject_changed' }.freeze

    # gone: tests no longer in the file. fresh: tests that are new to it.
    # The caller decides whether a gone test turned up in another file.
    # equivalents: groups of assertion names the project says make the same
    # check.
    def self.call(file, before, after, equivalents: [])
      named = same_name(before, after)
      gone = without(before, named.map(&:first))
      fresh = without(after, named.map(&:last))
      reworded = reworded(gone, fresh)
      Result.new(findings: (named + reworded).flat_map { |was, test| weaker(file, was, test, equivalents) },
        gone: without(gone, reworded.map(&:first)), fresh: without(fresh, reworded.map(&:last)))
    end

    # Pairs each test with the test of the same name after the change. A
    # file can hold several tests with one name: those are paired with the
    # one whose body is unchanged if there is one, and otherwise in the
    # order they appear, first with first.
    def self.same_name(before, after)
      waiting = after.group_by(&:name)
      unchanged = before.filter_map { |was| pair(was, waiting) { |test| test.body == was.body } }
      rest = without(before, unchanged.map(&:first)).filter_map { |was| pair(was, waiting) { true } }
      (unchanged + rest).sort_by { |was, _| before.index { |test| test.equal?(was) } }
    end

    # Takes the first waiting test of this name that fits, if any.
    def self.pair(was, waiting)
      candidates = waiting.fetch(was.name, [])
      place = candidates.index { |test| yield test }
      [was, candidates.delete_at(place)] if place
    end

    # The tests that are not, one for one, among those taken. Two tests can
    # be alike in every way and still be two tests.
    def self.without(tests, taken)
      tests.reject { |test| taken.any? { |other| other.equal?(test) } }
    end

    def self.deleted(file, test)
      Finding.new(file: file, test: test.name, rule: 'test_deleted', detail: "#{test.assertions.size} assertions")
    end

    # Pairs each test that has gone with the new test it became, surest
    # first: the same body written another way, then the body most like it,
    # then a one-line test with one value edited. Each new test is taken once.
    def self.reworded(gone, fresh)
      left = fresh.dup
      ways = [->(was) { left.find { |test| rewritten?(was, test) } },
              ->(was) { most_alike(was, left) },
              ->(was) { left.find { |test| one_edit?(was, test) } }]
      ways.each_with_object([]) do |way, pairs|
        without(gone, pairs.map(&:first)).each do |was|
          match = way.call(was)
          next unless match

          left.delete_at(left.index { |test| test.equal?(match) })
          pairs << [was, match]
        end
      end
    end

    # The same body written another way, as a formatter leaves it.
    def self.rewritten?(was, now)
      !was.form.nil? && was.form == now.form
    end

    def self.most_alike(was, tests)
      match = tests.max_by { |test| likeness(was, test) }
      match if match && likeness(was, match) >= SAME_TEST
    end

    # A one-line test whose only assertion had one value edited is the same
    # test. This is how a test with no name of its own is followed:
    # it { is_expected.to eq(5) } edited to expect 6.
    def self.one_edit?(was, now)
      [was, now].all? { |test| test.body.size == 1 && test.assertions.size == 1 } &&
        !edited_value(was.assertions.first, now.assertions.first).nil?
    end

    def self.likeness(was, now)
      shared = (was.body & now.body).size
      total = [was.body.size, now.body.size].max
      total.zero? ? 0.0 : shared.to_f / total
    end

    def self.weaker(file, was, now, equivalents)
      finding = ->(rule, **rest) { Finding.new(file: file, test: now.name, rule: rule, **rest) }
      lost = was.assertions.reject { |assertion| now.assertions.any? { |other| same_check?(assertion, other, equivalents) } }
      gained = now.assertions.reject { |assertion| was.assertions.any? { |other| same_check?(other, assertion, equivalents) } }
      found = lost.map do |assertion|
        edit = gained.find { |other| edited_value(assertion, other, equivalents) }
        next unless edit

        gained.delete(edit)
        before, after = edited_value(assertion, edit, equivalents)
        finding.call(EDITED.fetch(edit.sides[edited_place(assertion, edit, equivalents)], 'assertion_changed'),
          detail: edit.source, before: before, after: after)
      end
      found = found.zip(lost).map { |edited, assertion| edited || replaced(assertion, gained, finding) }
      mark_swapped(found, gained)
      found << finding.call('skip_added', detail: 'marked to be skipped') if ways_skipped(now) > ways_skipped(was)
      found << finding.call('no_assertions', detail: 'asserts nothing') if asserts_nothing?(now) && was.form != now.form
      found
    end

    # In how many ways a test is kept from running: skipped outright, on a
    # condition, or under a guard. A test given one more is run in fewer
    # places than it was, though it was already skipped in some. A reader
    # that only says whether a test is skipped counts that as one way.
    def self.ways_skipped(test)
      ways = test.skips if test.respond_to?(:skips)
      ways || (test.skipped ? 1 : 0)
    end

    # An assertion that is gone and was not edited. When the test has a new
    # assertion about the same thing, given at least as much to hold it to,
    # the old one was turned into the new one: the test still checks that
    # thing, so the assertion changed. Otherwise it was removed.
    def self.replaced(assertion, gained, finding)
      place = gained.index { |other| succeeds?(assertion, other) }
      return finding.call('assertion_removed', detail: assertion.source) unless place

      successor = gained.delete_at(place)
      finding.call('assertion_changed', detail: successor.source, before: assertion.source, after: successor.source)
    end

    # Whether one assertion could stand in for another: it is about
    # everything the other was about, and is given no fewer arguments. An
    # assertion the reader cannot read sides into has no successor.
    def self.succeeds?(was, now)
      about = subjects(was)
      about.any? && now.arguments.size >= was.arguments.size && (about - subjects(now)).empty?
    end

    def self.subjects(assertion)
      assertion.forms.each_index.select { |place| assertion.sides[place] == :subject }.map { |place| assertion.forms[place] }
    end

    # The assertions a test lost are marked swapped, one for each assertion
    # it gained that no edit accounts for.
    def self.mark_swapped(found, gained)
      removed = found.select { |finding| finding.rule == 'assertion_removed' }
      removed.first(gained.size).each { |finding| finding.swapped = true }
    end

    # Two assertions make the same check when they parse the same, or when the
    # project has declared their names equivalent and their arguments parse
    # the same.
    def self.same_check?(was, now, equivalents)
      was.form == now.form || (equivalent?(was.method, now.method, equivalents) && was.forms == now.forms) || same_unfolded?(was, now)
    end

    # A reader may give an assertion a second form, with each variable in it
    # replaced by what the test set the variable to. Two assertions that
    # match in that form make the same check with a variable renamed, pulled
    # out or put back in line.
    def self.same_unfolded?(was, now)
      was.respond_to?(:unfolded) && now.respond_to?(:unfolded) && was.unfolded == now.unfolded
    end

    # An RSpec expectation is named for its subject, direction and matcher,
    # such as "expect to have_selector". A declared name matches the matcher
    # when the subject and the direction are the same: declaring
    # [have_selector, have_shown] never lets to become not_to.
    def self.equivalent?(one, other, equivalents)
      *about, matcher = one.split
      *also_about, other_matcher = other.split
      one == other || declared?(one, other, equivalents) ||
        (about.any? && about == also_about && declared?(matcher, other_matcher, equivalents))
    end

    def self.declared?(one, other, equivalents)
      equivalents.any? { |group| group.include?(one) && group.include?(other) }
    end

    # A test with no assertions of its own still asserts when a hook in its
    # group does it for it.
    def self.asserts_nothing?(test)
      test.assertions.empty? && !test.hooked
    end

    # The one argument that differs between two calls of the same assertion,
    # or of two the project declared equivalent, as [before, after], when
    # everything else about them is the same.
    def self.edited_value(was, now, equivalents = [])
      place = edited_place(was, now, equivalents)
      [was.arguments[place], now.arguments[place]] if place
    end

    # Where that one differing argument is.
    def self.edited_place(was, now, equivalents = [])
      return unless equivalent?(was.method, now.method, equivalents) && was.arguments.size == now.arguments.size

      differing = was.forms.each_index.reject { |place| was.forms[place] == now.forms[place] }
      differing.first if differing.size == 1
    end
    private_class_method :same_name, :pair, :without, :reworded, :rewritten?, :most_alike, :one_edit?, :likeness, :weaker,
      :asserts_nothing?, :edited_value, :edited_place, :same_check?, :same_unfolded?, :equivalent?, :declared?, :mark_swapped, :replaced, :succeeds?, :subjects, :ways_skipped
  end
end

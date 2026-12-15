# frozen_string_literal: true

# Unit tests for the amendment inline diff (bead memberscharter-e1efd4).
#
# Deliberately DB-free: every case is a hand-written fixture string. The forum
# carries live member PII and real proposals, and nothing here may touch one.
#
# Run: bin/rails runner test/socfed/inline_html_diff_test.rb

require "minitest/autorun"

class InlineHtmlDiffTest < Minitest::Test
  D = Socfed::InlineHtmlDiff

  def marks(html)
    [html.scan(%r{<ins>(.*?)</ins>}m).flatten, html.scan(%r{<del>(.*?)</del>}m).flatten]
  end

  BLOCK_CLOSE = %r{</(?:p|li|h[1-6]|blockquote|div|tr|pre)>}i

  # Compare what a browser would SHOW. Nokogiri's #text runs adjacent blocks
  # together, so without a separator "<p>a.</p><p>b</p>" reads as "a.b" and a
  # trailing space before </p> — which renders identically either way — looks
  # like a difference.
  def text_of(html, drop:)
    fragment = Nokogiri::HTML5.fragment(html.dup.gsub(BLOCK_CLOSE, ' \0'))
    fragment.css(drop).each(&:remove)
    fragment.text.gsub(/\s+/, " ").strip
  end

  def test_identical_bodies_produce_no_marks
    body = "<p>Nothing has changed here.</p>"
    ins, del = marks(D.render(body, body))

    assert_empty ins
    assert_empty del
  end

  def test_single_word_substitution_marks_only_that_word
    old = "<p>this constitutes a data breach, since the data is ours.</p>"
    new = "<p>this constitutes a data breach, as the data is ours.</p>"
    ins, del = marks(D.render(old, new))

    assert_equal ["as"], ins
    assert_equal ["since"], del
  end

  # The defect that a healthy-looking mark COUNT hid: whitespace matches
  # everywhere, so LCS anchored on it and shattered one replaced phrase into a
  # word-by-word del/ins zigzag. Assert the shape, not just the tally.
  def test_replaced_phrase_stays_one_del_and_one_ins
    old = "<p>We are seeking advice on whether the risk is such that we report it.</p>"
    new = "<p>We are seeking advice on our responsibilities under GDPR.</p>"
    ins, del = marks(D.render(old, new))

    assert_equal 1, ins.length, "expected one insertion, got #{ins.inspect}"
    assert_equal 1, del.length, "expected one deletion, got #{del.inspect}"
    assert_equal "our responsibilities under GDPR.", ins.first
    assert_equal "whether the risk is such that we report it.", del.first
  end

  def test_pure_insertion_is_not_paired_with_a_deletion
    old = "<p>We are seeking legal advice.</p>"
    new = "<p>We are urgently seeking legal advice.</p>"
    ins, del = marks(D.render(old, new))

    assert_equal ["urgently"], ins
    assert_empty del
  end

  # Both directions must be recoverable, or the diff misrepresents the
  # amendment members are voting on.
  def test_round_trip_fidelity_in_both_directions
    old = "<p>Comrades,</p><p>the text is the property of the group, since it was written here.</p>"
    new = "<p>Comrades,</p><p>the text is the property of the federation, as it was written here.</p>"
    out = D.render(old, new)

    assert_equal text_of(new, drop: "del"), text_of(out, drop: "del")
    assert_equal text_of(old, drop: "ins"), text_of(out, drop: "ins")
  end

  # Caught by looking at the rendered page, not by counting marks: peeling the
  # shared whitespace outwards left the two marks of a substitution touching,
  # so "since" -> "as" rendered as "sinceas".
  def test_substitution_marks_do_not_run_together
    out = D.render("<p>a data breach, since the data</p>", "<p>a data breach, as the data</p>")

    refute_includes out, "</del><ins>"
    assert_includes Nokogiri::HTML5.fragment(out).text, "since as"
  end

  def test_words_are_not_glued_together_across_a_change
    old = "<p>alpha beta gamma</p>"
    new = "<p>alpha delta gamma</p>"

    assert_includes text_of(D.render(old, new), drop: "del"), "alpha delta gamma"
  end

  # Trailing whitespace before a block close is invisible; marking it would be
  # pure noise in the rendered diff.
  def test_whitespace_only_change_is_not_marked
    ins, del = marks(D.render("<p>Same sentence. </p>", "<p>Same sentence.</p>"))

    assert_empty ins
    assert_empty del
  end

  def test_added_link_markup_survives_and_is_not_marked_as_a_tag
    old = "<p>See the Points of Unity.</p>"
    new = '<p>See the <a href="https://example.org/pou">Points of Unity</a>.</p>'
    out = D.render(old, new)

    assert_includes out, 'href="https://example.org/pou"'
    assert_equal text_of(new, drop: "del"), text_of(out, drop: "del")
  end

  # A member-authored <del> must not be able to masquerade as a diff mark.
  def test_member_authored_marker_tags_are_stripped_before_diffing
    body = "<p>We <del>reject</del> this.</p>"
    ins, del = marks(D.render(body, body))

    assert_empty ins
    assert_empty del
  end

  def test_output_is_sanitized_and_html_safe
    old = "<p>hello</p>"
    new = "<p>hello</p><script>alert(1)</script>"
    out = D.render(old, new)

    assert_predicate out, :html_safe?
    refute_includes out, "<script"
  end

  def test_plain_text_attributes_such_as_titles_still_diff
    ins, del = marks(D.render("Data Breach", "Data Breach and Correction"))

    assert_equal ["and Correction"], ins
    assert_empty del
  end
end

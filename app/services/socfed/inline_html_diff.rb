# frozen_string_literal: true

require "diff/lcs"

module Socfed
  # An HTML-aware, word-level diff for rich-text bodies.
  #
  # Stock Decidim diffs amendment bodies with Diffy, which works line by line.
  # A Decidim rich-text body is a single line of HTML (`<p>..</p><p>..</p>` with
  # no newlines between the blocks), so every amendment renders as one
  # whole-document deletion followed by one whole-document insertion, with no
  # indication of what actually changed. Bead memberscharter-e1efd4.
  #
  # This renders ONE copy of the document instead, marking only the words that
  # really changed with <del> and <ins>.
  #
  # Structure follows the NEW version: tags that were removed are dropped
  # rather than marked, because re-emitting them would unbalance the markup.
  # Deleted *text* is always preserved.
  module InlineHtmlDiff
    # A tag is one atomic token; everything else is text to be split into words.
    TOKEN = /(<[^>]+>)|([^<]+)/m
    WORD_OR_SPACE = /\s+|\S+/
    WHITESPACE_ONLY = /\A\s*\z/
    LEADING_WHITESPACE = /\A\s*/
    TRAILING_WHITESPACE = /\s*\z/

    module_function

    # Returns sanitized, html_safe markup: the new document with inline marks.
    def render(old_html, new_html)
      old_tokens = tokenise(strip_markers(old_html))
      new_tokens = tokenise(strip_markers(new_html))

      sanitize(build(old_tokens, new_tokens))
    end

    # Member-authored <ins>/<del> would be indistinguishable from our own marks,
    # so unwrap them before diffing. Their text content survives.
    def strip_markers(html)
      fragment = Nokogiri::HTML5.fragment(html.to_s)
      fragment.css("ins, del").each { |node| node.replace(node.children) }
      fragment.to_html
    end

    def tokenise(html)
      tokens = []

      html.to_s.scan(TOKEN) do |tag, text|
        if tag
          tokens << tag
        else
          text.scan(WORD_OR_SPACE) { |chunk| tokens << chunk }
        end
      end

      tokens
    end

    def tag?(token)
      token.to_s.start_with?("<")
    end

    # Whitespace at the edges of a change belongs OUTSIDE the marks: a
    # highlight should begin and end on a word, not bleed across the gap next
    # to it. Only whitespace both sides agree on is peeled, and never so much
    # that a side would vanish.
    def peel_shared_whitespace(removed, added)
      sides = [removed, added].reject(&:empty?)
      return ["", ""] if sides.empty?

      lead = sides.map { |side| side[LEADING_WHITESPACE] }.uniq
      lead = lead.one? ? lead.first : ""
      trail = sides.map { |side| side[TRAILING_WHITESPACE] }.uniq
      trail = trail.one? ? trail.first : ""

      return ["", ""] if sides.any? { |side| side.length < lead.length + trail.length }

      [lead, trail]
    end

    def build(old_tokens, new_tokens)
      out = +""
      removed = +""
      added = +""

      flush = lambda do
        # A difference that is only whitespace is noise, not an edit. Emit it
        # unmarked so word boundaries survive, preferring the new spacing.
        if WHITESPACE_ONLY.match?(removed) && WHITESPACE_ONLY.match?(added)
          out << (added.empty? ? removed : added)
        else
          lead, trail = peel_shared_whitespace(removed, added)
          removed = removed[lead.length...(removed.length - trail.length)] unless removed.empty?
          added = added[lead.length...(added.length - trail.length)] unless added.empty?

          out << lead
          out << "<del>#{removed}</del>" unless removed.empty?
          # A substitution puts the two marks side by side, and peeling the
          # shared whitespace outwards leaves nothing between them — "since"
          # followed by "as" renders as "sinceas". Tokens are whole words, so
          # a separating space is always the right reading.
          out << " " unless removed.empty? || added.empty?
          out << "<ins>#{added}</ins>" unless added.empty?
          out << trail
        end

        removed = +""
        added = +""
      end

      Diff::LCS.sdiff(old_tokens, new_tokens).each do |change|
        old_token = change.old_element
        new_token = change.new_element

        case change.action
        when "="
          # Whitespace matches everywhere, so LCS anchors on it and shatters a
          # single replaced phrase into a word-by-word del/ins zigzag. Absorb
          # matched whitespace into an open change rather than closing it.
          if WHITESPACE_ONLY.match?(new_token) && !(removed.empty? && added.empty?)
            removed << new_token
            added << new_token
          else
            flush.call
            out << new_token
          end
        when "!"
          if tag?(old_token) || tag?(new_token)
            flush.call
            out << new_token.to_s
          else
            removed << old_token.to_s
            added << new_token.to_s
          end
        when "-"
          # A removed tag is dropped; the document follows the new structure.
          tag?(old_token) ? flush.call : removed << old_token.to_s
        when "+"
          if tag?(new_token)
            flush.call
            out << new_token
          else
            added << new_token.to_s
          end
        end
      end

      flush.call
      out
    end

    # Decidim's own scrubber, plus the two marker tags it deliberately strips
    # (see Decidim::DiffyExtension::UnescapedHtmlFormatter::TAGS).
    def allowed_tags
      @allowed_tags ||= (Decidim::UserInputScrubber.new.tags.to_a + %w(ins del)).uniq.freeze
    end

    def sanitize(html)
      sanitizer.sanitize(html, tags: allowed_tags)
    end

    def sanitizer
      @sanitizer ||= ActionView::Base.new(ActionView::LookupContext.new(nil), {}, nil)
    end
  end
end

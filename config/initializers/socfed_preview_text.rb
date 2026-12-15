# frozen_string_literal: true

# SocFed: readable preview text on cards and in other plain-text summaries.
#
# Bead memberscharter-5cc4ce. Trigger: the Basic Training "Modules" list
# (19 Nov 2026), where a card read "Watch it on YouTube.The speaker sets out...".
#
# Upstream: decidim-core 0.31.5
#   app/cells/decidim/card_l_cell.rb      (#description: list cards, 500 chars for blog posts)
#   app/cells/decidim/card_g_cell.rb      (#description: grid cards)
#   app/cells/decidim/activity_cell.rb    (#description: "last activity" cards, comments too)
#   app/helpers/decidim/sanitize_helper.rb (decidim_sanitize with strip_tags: true)
# All four build their text with ActionView's strip_tags. Re-verify on every
# Decidim upgrade.
#
# ---------------------------------------------------------------------------
# 1. strip_tags removes "</p><p>" and puts nothing in its place, so the last
#    word of one paragraph runs into the first word of the next. Before the
#    tags are stripped, a space goes after each closing block tag (paragraph,
#    heading, list item, quote, div and similar) and after each <br>, unless
#    whitespace already follows it or the text ends there.
#
# 2. Each Basic Training post opens with the video embed, then the line
#    "Can't play the video? Watch it on YouTube." (basic-training/content.rb,
#    FALLBACK_LEAD). The embed has no text, so that line became the start of
#    every card. A paragraph that begins with those words is dropped from
#    plain-text output. On the post page the body is rendered as HTML, not
#    through strip_tags, so the line stays under the player there.
#
# strip_tags only makes plain text, so formatted pages (posts, comments,
# meeting descriptions) are not touched. Plain text elsewhere (search results,
# notification text) gets the same spacing, which is the same fix.
#
# Prepended to ActionView::Helpers::SanitizeHelper. On Ruby 3 a prepend to a
# module reaches the classes and modules that already include it, so cells,
# helpers and views loaded before this file are covered too.
module SocfedPreviewText
  # A run of closing block tags and <br>s, with any whitespace between them,
  # counts as one break: "</p></li><li>" gets one space, not two.
  BLOCK_END = %r{(?>(?:(?:</(?:p|div|li|dt|dd|h[1-6]|blockquote|pre|ul|ol|table|tr|td|th|figure|figcaption|section|article)\s*>|<br\s*/?>)\s*)+)(?!\z)}i

  # The first words of the line under each Basic Training video
  # (BasicTraining::FALLBACK_LEAD), with a straight or curly apostrophe.
  VIDEO_FALLBACK = /\A\s*Can['’]t play the video\?/i
  VIDEO_FALLBACK_HINT = "play the video"

  module_function

  def spaced(html)
    html.gsub(BLOCK_END) { |run| run.match?(/\s\z/) ? run : "#{run} " }
  end

  def without_video_fallback(html)
    return html unless html.include?(VIDEO_FALLBACK_HINT)

    fragment = Nokogiri::HTML5.fragment(html)
    dropped = fragment.css("p").select { |p| p.text.match?(VIDEO_FALLBACK) }
    return html if dropped.empty?

    dropped.each(&:remove)
    fragment.to_html
  end

  def prepare(html)
    spaced(without_video_fallback(html.to_str))
  end

  module StripTags
    def strip_tags(html)
      html.is_a?(String) ? super(SocfedPreviewText.prepare(html)) : super
    end
  end
end

unless ActionView::Helpers::SanitizeHelper.ancestors.include?(SocfedPreviewText::StripTags)
  ActionView::Helpers::SanitizeHelper.prepend(SocfedPreviewText::StripTags)
end

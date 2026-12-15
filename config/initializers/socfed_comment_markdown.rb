# frozen_string_literal: true

# SocFed: let the formatting people type into a comment survive to the page.
#
# Bead memberscharter-bc74df. Trigger: comment 374 (debate 46, 7 Oct 2026), a
# long numbered list with bullet points under each number, rendered as one
# run-together block with every number and bullet gone.
#
# Upstream: decidim-comments 0.31.5
#   app/models/decidim/comments/comment.rb            (#formatted_body)
#   lib/decidim/comments/markdown.rb                  (Redcarpet renderer)
#   app/scrubbers/decidim/comments/user_input_scrubber.rb
# Same code on upstream develop as of 7 Oct 2026. Re-verify on every Decidim
# upgrade.
#
# ---------------------------------------------------------------------------
# Upstream formatted_body is
#   ContentProcessor.render(sanitize(Redcarpet(body)), "div")
# and each stage undoes the one before it:
#
# 1. Redcarpet turns the Markdown into strong/em/ol/ul/li/code/a ...
# 2. ... then UserInputScrubber permits only p and blockquote, so every one of
#    those tags is deleted and only its text is left. (MarkdownRender#emphasis
#    also turns *x* back into _x_ on purpose, to protect snake_case words.)
# 3. ContentProcessor.render finishes with simple_format, which puts a <br />
#    on every newline Redcarpet left BETWEEN tags.
# 4. Redcarpet (lax_spacing: false) only starts a list after a blank line, and
#    its <ol> has no start attribute, so "1. ... - bullet ... 2. ..." restarts
#    at 1 after every bullet list.
#
# This replaces the pipeline with:
#   CommonMark (already in the bundle, decidim-core depends on commonmarker)
#     HARDBREAKS: one newline is a line break, as people expect in a comment box
#     no UNSAFE:  raw HTML in the body is omitted, never passed through
#     no autolink: bare URLs are left to Decidim's LinkRenderer, as before
#   -> headings become a bold paragraph (a comment is not a document)
#   -> images become their link (no_images upstream; we keep the URL visible)
#   -> scrubber permitting the tags CommonMark emits for ordinary formatting
#   -> ContentProcessor.render_without_format: mentions, hashtags and links
#      exactly as upstream, but without the simple_format pass (CommonMark has
#      already made the paragraphs and line breaks).
#
# Render-time only: the stored body is untouched, so every existing comment,
# 374 included, renders correctly the moment this loads, and removing this
# file restores upstream behaviour exactly.
#
# Mentions: user and proposal mentions are stored as bare gid:// strings and
# are expanded by the content renderers AFTER this scrubber, so their HTML
# (socfed_proposal_mention_render.rb included) never passes through it.
# CommonMark leaves a gid:// string alone: no emphasis inside a word, and no
# autolink because the extension is off.
# ---------------------------------------------------------------------------

require "commonmarker"

module SocfedCommentMarkdown
  # The tags CommonMark produces for everyday comment formatting. Not h1-h6
  # (rewritten to p>strong below), not img (rewritten to a link), not tables
  # (the extension is off), not raw HTML (omitted by CommonMark itself).
  ALLOWED_TAGS = %w(p br strong em del ol ul li blockquote code pre a).freeze

  # start keeps a list's numbering after it is interrupted ("4." after a
  # bullet list renders <ol start="4">). href is only kept on <a>, and Loofah
  # drops any href whose protocol is not on its safe list (javascript: etc);
  # LinkRenderer then rewrites every <a> with its own target/rel.
  ALLOWED_ATTRIBUTES = { "ol" => %w(start), "a" => %w(href) }.freeze

  # commonmarker 2 turns on several extensions by default. Keep what the
  # 0.x call used: hard line breaks and strikethrough, raw HTML omitted.
  COMMONMARKER_OPTIONS = {
    render: { hardbreaks: true, unsafe: false },
    extension: { strikethrough: true, table: false, autolink: false, tasklist: false,
                 tagfilter: false, shortcodes: false, header_ids: nil }
  }.freeze

  class Scrubber < Rails::Html::PermitScrubber
    def initialize
      super
      self.tags = ALLOWED_TAGS
      self.attributes = ALLOWED_ATTRIBUTES.values.flatten.uniq
    end

    # PermitScrubber's attribute list is global, so first drop anything this
    # tag may not carry; super then applies Loofah's protocol check to href.
    def scrub_attributes(node)
      allowed = ALLOWED_ATTRIBUTES.fetch(node.name, [])
      node.attribute_nodes.each { |attr| attr.remove unless allowed.include?(attr.name) }
      super
    end
  end

  def formatted_body(override_translation = nil)
    html = socfed_markdown_html(translated_body(override_translation).to_s)
    clean = Rails::Html::SafeListSanitizer.new.sanitize(html, scrubber: SocfedCommentMarkdown::Scrubber.new)
    rendered = Decidim::ContentProcessor.render_without_format(clean)
    %(<div>#{rendered}</div>).html_safe # rubocop:disable Rails/OutputSafety
  end

  private

  def socfed_markdown_html(text)
    return "" if text.blank?

    html = Commonmarker.to_html(text, options: SocfedCommentMarkdown::COMMONMARKER_OPTIONS)
    fragment = Nokogiri::HTML5.fragment(html)

    fragment.css("h1, h2, h3, h4, h5, h6").each do |heading|
      strong = fragment.document.create_element("strong")
      heading.children.each { |child| strong.add_child(child) }
      heading.add_child(strong)
      heading.name = "p"
    end

    fragment.css("img").each do |img|
      src = img["src"].to_s
      alt = img["alt"].to_s
      label = alt.presence || src
      link = fragment.document.create_element("a", label, href: src)
      img.replace(link)
    end

    fragment.to_html
  end
end

Rails.application.config.to_prepare do
  target = Decidim::Comments::Comment
  target.prepend(SocfedCommentMarkdown) unless target.ancestors.include?(SocfedCommentMarkdown)
end

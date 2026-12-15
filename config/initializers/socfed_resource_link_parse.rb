# frozen_string_literal: true

# SocFed: stop a linked proposal/meeting URL in rich text from being rewritten
# inside its own href, and corrupting further on every later save.
#
# Bead memberscharter-f7af64.
#
# Upstream: decidim-core 0.31.5
#   lib/decidim/content_parsers/resource_parser.rb
#   lib/decidim/content_renderers/mention_resource_renderer.rb
#   lib/decidim/content_renderers/resource_renderer.rb
# Re-verify on every Decidim upgrade.
#
# ---------------------------------------------------------------------------
# Seen on meeting 80's agenda (29 Sep 2026). A proposal URL pasted into a
# rich-text field arrives from the editor autolinked:
#   <a href="https://forum.../proposals/479">https://forum.../proposals/479</a>
#
# 1. ResourceParser#parse_for_urls gsubs the WHOLE string, attributes
#    included, so both copies of the URL become the GID and the stored body is
#      <a href="gid://.../Proposal/479">gid://.../Proposal/479</a>
#    (PaperTrail version 11049.)
#
# 2. Any rich-text edit form loads the field through
#    MentionResourceRenderer#render(editor: true), which also gsubs the whole
#    string, so the GID inside href="..." becomes
#      <span data-type="mentionResource" data-id="..." data-label="...">...</span>
#    i.e. a tag inside an attribute. The editor and sanitiser mangle that, and
#    the form saves the wreckage back. Every save of the form, even a pure
#    reorder of agenda items, adds one more nesting level (versions 11072 and
#    11080). The public page then prints the leftover `" data-label="...">`
#    as text in front of the chip.
#
# Fix, on the parse side, which is where the bad shape is created:
#   * an autolinked resource URL (link text == href, and it resolves to a
#     resource of this parser's type) is unwrapped to its plain URL, so it is
#     stored as the bare GID, the same thing the `#` mention picker stores and
#     which survives an edit round-trip;
#   * URLs and ~ids are then rewritten in TEXT NODES only, and never in text
#     inside a remaining <a> (a link with its own wording keeps its URL and
#     its wording, instead of gaining a chip nested inside an anchor).
# Plain-text content (comments) still takes upstream's path untouched.
#
# And on the render side, as a guard for any `href="gid://..."` already
# stored: the anchor is unwrapped before the GID is replaced, for both the
# editor and the public render. A gid:// href is never a followable link, so
# nothing of value is lost.
# ---------------------------------------------------------------------------

module SocfedResourceLinkParse
  def rewrite
    return super unless content.is_a?(String) && content.include?("<") && html_content?

    fragment = html_fragment
    socfed_unwrap_autolinks(fragment)

    fragment.xpath(".//text()[not(ancestor::a)]").each do |node|
      before = node.text
      after = parse_for_ids(parse_for_urls(before))
      node.content = after unless after == before
    end

    fragment.to_s
  end

  private

  def socfed_unwrap_autolinks(fragment)
    fragment.css("a[href]").each do |anchor|
      href = anchor["href"].to_s.strip
      next if href.empty? || anchor.text.strip != href

      match = href[/\A#{url_regex}/]
      next if match.nil? || resource_from_url_match(match).nil?

      anchor.replace(Nokogiri::XML::Text.new(href, fragment.document))
    end
  end
end

module SocfedResourceLinkRenderGuard
  # <a ... href="gid://...">inner</a>, whatever else the anchor carries (the
  # LinkRenderer runs first and adds target/rel).
  GID_ANCHOR = %r{<a\b[^>]*?\bhref="(gid://[^"]+)"[^>]*>(.*?)</a>}im

  def render(*args, **kwargs)
    if @content.is_a?(String) && @content.include?('href="gid://')
      @content = @content.gsub(GID_ANCHOR) do
        gid = Regexp.last_match(1)
        inner = Regexp.last_match(2).to_s
        inner.strip == gid ? gid : "#{inner} #{gid}"
      end
    end
    super
  end
end

Rails.application.config.to_prepare do
  parser = Decidim::ContentParsers::ResourceParser
  parser.prepend(SocfedResourceLinkParse) unless parser.ancestors.include?(SocfedResourceLinkParse)

  [Decidim::ContentRenderers::MentionResourceRenderer, Decidim::ContentRenderers::ResourceRenderer].each do |renderer|
    renderer.prepend(SocfedResourceLinkRenderGuard) unless renderer.ancestors.include?(SocfedResourceLinkRenderGuard)
  end
end

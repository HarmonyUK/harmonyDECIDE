# frozen_string_literal: true

# SocFed: make a proposal mention inside a comment render as the chip it was
# meant to be, and stop it destroying a deep link on the way.
#
# Beads memberscharter-cc81c0 (deep link) and memberscharter-cb5fde (chip).
#
# Upstream: decidim-core 0.32.3
#   lib/decidim/content_renderers/mention_resource_renderer.rb
#   app/packs/stylesheets/decidim/_rich_text.scss
# Re-verify on every Decidim upgrade.
#
# ---------------------------------------------------------------------------
# Three separate upstream defects, all landing on the same rendered comment.
#
# 1. The deep link is dropped (cc81c0).
#    Decidim::ContentParsers::ResourceParser matches a proposal URL only up to
#    the last digit after /proposals/ (URL_REGEX_END_CHAR = '[\d]'), so a
#    pasted
#      https://forum.../f/89/proposals/87?commentId=260#comment_260
#    is rewritten to a bare GID and the ?query/#fragment is left sitting in the
#    body as plain text. The renderer's GLOBAL_ID_REGEX does not match it
#    either, so it survives all the way to the page as literal
#    "?commentId=260#comment_260" printed after the link, while the link itself
#    points at the proposal rather than at the comment that was linked.
#
#    ⚠ The tail is NOT lost from the stored body — verified against comment 264
#    on 6 Sep 2026, whose body is literally
#      "...here: gid://harmony-decide/Decidim::Proposals::Proposal/87?commentId=260#comment_260"
#    That is why this is a render-time fix and needs no data migration: every
#    already-damaged comment is repaired the moment this loads. (The bead
#    originally called this write-time corruption. It is not.)
#
# 2. The chip is stacked over three lines (cb5fde, cause A).
#    mention_title builds its HTML as a multi-line Ruby string literal, and
#    Comment#formatted_body finishes with ContentProcessor.render -> simple_format,
#    which turns those source newlines into <br />.
#
# 3. The avatar has no size (cb5fde, cause B).
#    The only .editor-mention img rule upstream ships is scoped to
#    .rich-text-display, but comment bodies render inside .editor-content
#    (decidim-comments show.erb). mention_avatar also stamps class='not-prose',
#    opting the image out of the prose styles .editor-content does apply. Only
#    preflight img{max-width:100%;height:auto} survives, so the image renders at
#    intrinsic size: 23x40 for a portrait :thumb, and a 200x200 grey block for
#    the default-avatar.svg that every avatar-less author gets.
#
# The sizing is applied as an inline style rather than as SCSS on purpose. The
# app-level fix would be app/packs/stylesheets/decidim/decidim_application.scss,
# which needs a full assets rebuild to take effect; an inline style needs a
# restart, applies in .editor-content and .rich-text-display alike, and beats
# .not-prose without an !important. Same reasoning as
# socfed_amendment_inline_diff.rb.
# ---------------------------------------------------------------------------

module SocfedProposalMentionRender
  # Upstream's GLOBAL_ID_REGEX, kept as capture group 1.
  GID_REGEX = %r{gid://[\w-]+/Decidim::Proposals::Proposal/\d+}

  # The ?query and/or #fragment left behind by the parser. Deliberately narrow:
  # no whitespace and no < > " ', so it can never escape the href attribute or
  # run past the end of what was one URL. Repeated so that "?a=b#c" is taken as
  # a whole (the character class excludes # so the ? branch stops there).
  TAIL_REGEX = %r{(?:[?#][A-Za-z0-9\-_=&%+.~:/\[\]]*)+}

  MENTION_REGEX = /(#{GID_REGEX})(#{TAIL_REGEX})?/o

  # "...comment here: <link>." must not put the full stop inside the href.
  TRAILING_PUNCTUATION = /[.,;:!]+\z/

  # The declarations upstream's .rich-text-display .editor-mention rule applies
  # (inline-flex items-center align-bottom font-semibold underline
  # text-secondary; img w-5 h-5 rounded-full; span ml-1), written out so they
  # apply wherever the mention lands.
  #
  # object-fit:cover is ours: w-5 h-5 alone squashes a portrait :thumb into a
  # 20x20 box, which is the distortion this bead is about.
  MENTION_STYLE = "display:inline-flex;align-items:center;vertical-align:bottom;" \
                  "font-weight:600;text-decoration:underline;color:var(--secondary)"
  AVATAR_STYLE  = "width:1.25rem;height:1.25rem;border-radius:9999px;object-fit:cover;flex-shrink:0"
  LABEL_STYLE   = "margin-left:0.25rem"

  # Replaces upstream's render/replace_pattern pair so the tail is matched as
  # part of the mention and re-attached to the link target.
  #
  # editor: true is left entirely to upstream. There the mention becomes a
  # TipTap node keyed on the bare GID and the tail stays adjacent plain text,
  # which is what survives an edit round-trip; rewriting it here would change
  # what gets stored, not just what gets shown.
  #
  # plain: true (0.32: debate cards, resource presenters) is left to upstream
  # too: it wants the title as text, not a link.
  def render(editor: false, plain: false, **_options)
    return super if editor || plain
    return content unless content.respond_to?(:gsub)

    content.gsub(MENTION_REGEX) do
      gid = Regexp.last_match(1)
      tail = Regexp.last_match(2).to_s

      trailing = tail[TRAILING_PUNCTUATION].to_s
      tail = tail[0, tail.length - trailing.length].to_s
      tail = "" if ["?", "#"].include?(tail)

      begin
        resource = GlobalID::Locator.locate(gid)
        socfed_mention_link(resource, tail) + trailing
      rescue ActiveRecord::RecordNotFound
        # Upstream drops the whole mention for a deleted proposal. Keep that,
        # but do not eat the sentence punctuation that followed it.
        trailing
      end
    end
  end

  protected

  def socfed_mention_link(resource, tail)
    link_to(mention_title(resource), "#{resource_path(resource)}#{tail}")
  end

  # Single line, so simple_format has no newline to turn into a <br />.
  def mention_title(resource)
    # html_escape: true, unlike upstream. The title is interpolated into an
    # html_safe string here, downstream of the comment body's own sanitiser, so
    # unescaped it is an injection point owned by whoever titled the proposal.
    title = presenter_for(resource).title(html_escape: true)

    [
      %(<span class="editor-mention" style="#{MENTION_STYLE}">),
      mention_avatar(resource),
      %(<span style="#{LABEL_STYLE}">), title, "</span>",
      "</span>"
    ].join.html_safe # rubocop:disable Rails/OutputSafety
  end

  def mention_avatar(resource)
    url = resource.authors.first&.presenter&.avatar_url(:thumb)
    return "" if url.blank?

    %(<img src="#{ERB::Util.html_escape(url)}" class="not-prose" style="#{AVATAR_STYLE}" />)
  end
end

Rails.application.config.to_prepare do
  target = Decidim::ContentRenderers::MentionResourceRenderer
  target.prepend(SocfedProposalMentionRender) unless target.ancestors.include?(SocfedProposalMentionRender)
end

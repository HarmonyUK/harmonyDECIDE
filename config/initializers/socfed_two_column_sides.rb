# frozen_string_literal: true

# SocFed: a random lead side and a phone side switch for two-column debates.
#
# Bead memberscharter-6fc18d, design doc-nak (memberscharter DOCA).
#
# Upstream: decidim-comments 0.32.3
#   app/cells/decidim/comments/two_columns_comments_cell.rb
#     (#call, #initialize_comments, #find_top_comment, #load_closed_comments,
#     #comments_count_by_alignment, @mobile_comments)
#   app/cells/decidim/comments/two_columns_comments/show.erb (overridden in this app)
# Ported from SocFed's 0.31.5 version. Re-verify on every Decidim upgrade.
#
# Stock always puts In favor first: the left desktop column and the first top
# comment of a closed debate. Each render of the comments section now draws a
# lead side (In favor or Against) and uses it for both, for the lifted top
# comments at the head of the phone list, and for the order of the phone
# switch's buttons. Stock 0.32's phone list is one list in the chosen order,
# not interleaved by side, so the lead side does not reorder it. The switch is
# in the show.erb override; the side marker on each thread is in the
# comment_thread/show.erb override. Posted comments go through
# window.socfedTwoColumnAddThread (defined in show.erb) from create.js.erb.
#
# memberscharter-1df43e: stock draws every comment twice on a two-column
# debate, once in the desktop columns and once in the phone list, with the same
# ids in both copies. Decidim binds the "..." menu and the edit and report
# dialogs by id, so the phone copy's menu never opened and Edit on desktop
# opened two dialogs. phone_copy gives the phone copy its own ids. The
# comment_N id stays shared, so links to #comment_N and the stock
# comments:loaded lookup are unchanged; the update.js.erb, delete.js.erb and
# votes/create.js.erb overrides change every copy of comment_N. The index.js.erb
# and load_more_comments.js.erb overrides keep the phone ids on comments the
# page fetches after it loads.
#
# memberscharter-f37bb6: stock lifts the top comment of each side only when a
# debate is closed. Here it is also lifted once the end time has passed
# (SocfedDebateEnd.top_comments_lifted?, in socfed_debate_end.rb), and a
# deleted or moderated comment is never the one lifted.
module SocfedTwoColumnSides
  PHONE_SUFFIX = "-socfed-phone"
  SHARED_ID = /\Acomment_\d+\z/
  # A start tag. Comment text never holds a raw "<": the sanitizer and ERB both
  # escape it. They do NOT escape " in text, so id="x" typed in a comment body
  # is text, and only text inside a tag counts as an attribute.
  TAG = /<[^<>]*>/
  ATTRIBUTE = /(\s([\w:.-]+)=")([^"]*)(")/
  TOKEN = /[^\s]+/
  # Attributes that name an id. Nothing else is renamed.
  REFERENCES = %w(
    id for href data-target data-dialog data-dialog-open data-dialog-close aria-controls
    aria-labelledby aria-describedby data-remaining-characters
  ).to_set.freeze

  # 1 = In favor, -1 = Against. One draw per render of the comments section.
  def self.draw_lead
    SecureRandom.random_number(2).zero? ? 1 : -1
  end

  # The comment HTML with PHONE_SUFFIX added to every id except comment_N, and
  # to every token in a REFERENCES attribute that names one of those ids
  # ("#id" included). Only start tags are read or changed, never text.
  def self.phone_copy(html)
    source = html.to_s
    tags = source.scan(TAG)
    ids = tags.flat_map { |tag| tag.scan(/\sid="([^"]+)"/).flatten }.reject { |id| SHARED_ID.match?(id) }.to_set
    return html if ids.empty?

    out = source.gsub(TAG) do |tag|
      tag.gsub(ATTRIBUTE) do
        head = Regexp.last_match(1)
        name = Regexp.last_match(2)
        value = Regexp.last_match(3)
        tail = Regexp.last_match(4)
        next "#{head}#{value}#{tail}" unless REFERENCES.include?(name)

        renamed = value.gsub(TOKEN) do |token|
          ids.include?(token.delete_prefix("#")) ? "#{token}#{PHONE_SUFFIX}" : token
        end
        "#{head}#{renamed}#{tail}"
      end
    end
    source.html_safe? ? out.html_safe : out
  end

  module Cell
    def call
      @socfed_lead = SocfedTwoColumnSides.draw_lead
      super
    end

    private

    # Stock lifts the top comments only when model.closed?.
    def initialize_comments
      super
      load_closed_comments if !model.closed? && SocfedDebateEnd.top_comments_lifted?(model)
    end

    # Stock ranks deleted and moderated comments too, and would lift their
    # placeholder. Filter by id: stock selects "*" and orders by a bare
    # created_at, so a join on moderations (not_hidden) would make the query
    # ambiguous.
    def find_top_comment(comments)
      return super unless SocfedDebateEnd.in_org?(model)

      super(comments.where(id: comments.not_hidden.not_deleted.reorder(nil).select(:id)))
    end

    # The two desktop columns and the switch's side buttons, lead side first.
    def socfed_columns
      columns = [
        { side: 1, top: @top_comment_in_favor, comments: @sorted_comments_in_favor, has_more: @has_more_in_favor,
          icon: "thumb-up-line", title: t("decidim.components.comments.in_favor") },
        { side: -1, top: @top_comment_against, comments: @sorted_comments_against, has_more: @has_more_against,
          icon: "thumb-down-line", title: t("decidim.components.comments.against") }
      ]
      @socfed_lead == -1 ? columns.reverse : columns
    end

    # The lifted top comments for the head of the phone list, lead side first.
    # Stock 0.32 does not lift them on phones at all.
    def socfed_phone_tops
      return [] unless SocfedDebateEnd.top_comments_lifted?(model)

      socfed_columns.filter_map { |col| col[:top] }
    end

    # The rest of the phone list's first page: stock's list without the lifted
    # top comments. Load more keeps stock's offset (@mobile_comments.size) and
    # skips a comment already in the list.
    def socfed_phone_comments
      top_ids = socfed_phone_tops.map(&:id)
      @mobile_comments.reject { |comment| top_ids.include?(comment.id) }
    end

    # Top-level comments on each side, the same count stock uses for load more.
    def socfed_side_counts
      comments_count_by_alignment
    end

    def socfed_phone_copy(html)
      SocfedTwoColumnSides.phone_copy(html.to_s)
    end
  end
end

Rails.application.config.to_prepare do
  Decidim::Comments::TwoColumnsCommentsCell.prepend(SocfedTwoColumnSides::Cell)
end

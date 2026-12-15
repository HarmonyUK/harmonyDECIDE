# frozen_string_literal: true

# SocFed: a Reply button on comments at the depth limit.
#
# Bead memberscharter-894955. Trigger: comment 406 (proposal 500, Comms WG,
# 8 Oct 2026) sat at depth 3, so stock showed it with no Reply button and a participant
# F could not answer it.
#
# Upstream: decidim-comments 0.32.3
#   app/models/decidim/comments/comment.rb      (MAX_DEPTH = 3, validated)
#   app/cells/decidim/comments/comment_cell.rb  (#can_reply? hides Reply at MAX_DEPTH)
#   app/cells/decidim/comments/comment_form_cell.rb (#form_object)
# Re-verify on every Decidim upgrade.
#
# A comment at MAX_DEPTH now shows Reply. Its reply form posts to the comment's
# PARENT, so the reply is stored at MAX_DEPTH too, as the next sibling. The
# depth validation is unchanged: threads never get deeper than upstream allows.
#
# The reply notification goes to the author of the comment the reply is stored
# under (the parent), not to the person being answered. So the form opens with
# "@<nickname> " of the answered comment's author already typed: Decidim's
# mention notification tells them. The replier can delete it. No prefill when
# you answer yourself, or when the author has no nickname the mention parser
# can match (\w+ only; see Decidim::ContentParsers::UserParser::MENTION_REGEX).
#
# In the full thread, stock create.js.erb adds the reply at the end of the
# parent's replies. In single-comment view (?commentId=) the parent is not on
# the page, so the app's create.js.erb override sends the browser to the new
# reply's own single view instead (memberscharter-660ce0).
module SocfedDepthLimitReply
  MENTIONABLE_NICKNAME = /\A\w+\z/

  def self.at_limit?(comment)
    comment.is_a?(Decidim::Comments::Comment) && comment.depth >= Decidim::Comments::Comment::MAX_DEPTH
  end

  module CommentCell
    private

    # Same rules as upstream #can_reply?, except that at the depth limit the
    # parent (where the reply will be stored) must accept the new comment,
    # instead of this comment, which never does at MAX_DEPTH.
    def can_reply?
      return super unless SocfedDepthLimitReply.at_limit?(model)
      return false if two_columns_layout?

      parent = model.commentable
      return false unless parent.is_a?(Decidim::Comments::Comment)
      if current_participatory_space
        return true if user_has_any_role?(current_user, current_participatory_space)
        return false unless current_participatory_space.can_participate?(current_user)
      end

      user_signed_in? && parent.accepts_new_comments? &&
        root_commentable.user_allowed_to_comment?(current_user)
    end
  end

  module CommentFormCell
    private

    def form_object
      return super unless SocfedDepthLimitReply.at_limit?(model)

      Decidim::Comments::CommentForm.new(
        commentable_gid: model.commentable.to_signed_global_id.to_s,
        alignment: 0,
        body: socfed_mention_prefill
      )
    end

    def socfed_mention_prefill
      author = model.author
      return unless author.is_a?(Decidim::User)
      return if author.deleted?
      return if current_user && author.id == current_user.id

      nickname = author.nickname.to_s
      return unless nickname.match?(SocfedDepthLimitReply::MENTIONABLE_NICKNAME)

      "@#{nickname} "
    end
  end
end

Rails.application.config.to_prepare do
  [
    [Decidim::Comments::CommentCell, SocfedDepthLimitReply::CommentCell],
    [Decidim::Comments::CommentFormCell, SocfedDepthLimitReply::CommentFormCell]
  ].each do |target, mod|
    target.prepend(mod) unless target.ancestors.include?(mod)
  end
end

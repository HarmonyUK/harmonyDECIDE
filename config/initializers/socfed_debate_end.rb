# frozen_string_literal: true

# SocFed: what changes when a two-sided debate ends.
#
# Bead memberscharter-f37bb6 (slice 2 of memberscharter-d16883), plan doc-h7j,
# design doc-p3f (memberscharter DOCA).
#
# Upstream: decidim 0.31.5
#   decidim-debates  app/models/decidim/debates/debate.rb (#finished?, #closed?)
#   decidim-comments lib/decidim/comments/commentable.rb
#     (#user_allowed_to_vote_comment?, which Debate does not override)
#   decidim-comments app/permissions/decidim/comments/permissions.rb
#     (#can_vote_comment? asks the commentable)
#   decidim-comments app/commands/decidim/comments/vote_comment.rb
#   decidim-comments app/commands/decidim/comments/delete_comment.rb
#   decidim-comments app/commands/decidim/comments/update_comment.rb
#   decidim-comments app/forms/decidim/comments/comment_form.rb
#     (#commentable_can_have_comments)
#   decidim-comments app/controllers/decidim/comments/comments_controller.rb (#destroy)
#   decidim-comments app/cells/decidim/comments/comment_cell.rb (#cache_hash)
#   decidim-comments app/cells/decidim/comments/comment/votes.erb (overridden in this app)
# Re-verify on every Decidim upgrade.
#
# In org 6, once a two-sided debate has ended (its end time has passed, or it
# was closed), nobody can like or dislike its comments, or take back a like or
# a dislike. The counts stay on the page as text, so readers can see why each
# top comment won. The top comments themselves are lifted in
# socfed_two_column_sides.rb.
#
# Votes are refused in two places. VotesController asks the comments
# Permissions, which asks Debate#user_allowed_to_vote_comment?. The GraphQL
# `comment { upVote }` and `downVote` mutations check only that the comment can
# be read, never the :vote permission, and call VoteComment directly, so
# VoteComment refuses too. It also refuses a vote on a comment whose debate is
# trashed (root_commentable is then nil), as the comments Permissions already
# do for the vote button.
#
# memberscharter-f05913: the comments are final at the end too. Their authors
# can no longer delete or edit them. CommentsController#destroy and #update
# ask the comments Permissions for :destroy and :update, which stock grants to
# the author, so Permissions refuses them; DeleteComment and UpdateComment
# refuse as well. Stock refuses most edits already (CommentForm checks
# accepts_new_comments?), but not by anyone with a role in the space or the
# organisation, whom the form lets through. Stock has no GraphQL delete or
# edit mutation. The comments of a trashed debate stay final too
# (root_commentable is then nil, so the debate is looked up with_deleted).
# Moderators still hide comments, and an admin may still move the end time
# forward, which re-opens the debate.
#
# A deleted or moderated comment is never lifted as a top comment in org 6;
# the next one in the ranking is. Stock ranks every comment on the side.
module SocfedDebateEnd

  def self.debate?(resource)
    resource.is_a?(Decidim::Debates::Debate)
  end

  def self.in_org?(debate)
    # Harmony's install has one organisation, so this is always true. SocFed
    # limited it to its organisation 6.
    debate.component&.organization.present?
  end

  def self.ended?(debate)
    debate.closed? || debate.finished?
  end

  # The comments on this commentable are final: an ended two-sided debate in
  # org 6. Nobody votes on them and their authors cannot delete them.
  def self.comments_final?(commentable)
    debate?(commentable) && ended?(commentable) && commentable.two_columns_layout? && in_org?(commentable)
  end

  def self.votes_closed?(commentable)
    comments_final?(commentable)
  end

  # The comment belongs to a debate whose comments are final, also when the
  # debate is trashed.
  def self.comment_final?(comment)
    return false unless comment

    root = comment.root_commentable
    if root.nil? && comment.decidim_root_commentable_type == Decidim::Debates::Debate.name
      root = Decidim::Debates::Debate.with_deleted.find_by(id: comment.decidim_root_commentable_id)
    end
    comments_final?(root)
  end

  # The two-column comments show the top comment of each side first. Stock
  # does this for closed debates only; in org 6 it also does it once the end
  # time has passed.
  def self.top_comments_lifted?(debate)
    return false unless debate?(debate)

    debate.closed? || (in_org?(debate) && debate.finished?)
  end

  module Debate
    def user_allowed_to_vote_comment?(user)
      return false if SocfedDebateEnd.votes_closed?(self)

      super
    end
  end

  module VoteComment
    def call
      root = @comment&.root_commentable
      return broadcast(:invalid) if root.nil? || SocfedDebateEnd.votes_closed?(root)

      super
    end
  end

  module DeleteComment
    def call
      return broadcast(:invalid) if SocfedDebateEnd.comment_final?(comment)

      super
    end
  end

  module UpdateComment
    def call
      return broadcast(:invalid) if SocfedDebateEnd.comment_final?(comment)

      super
    end
  end

  # Stock grants :update and :destroy to the comment's author.
  module CommentPermissions
    def permissions
      if permission_action.subject == :comment && %i(update destroy).include?(permission_action.action) &&
         SocfedDebateEnd.comment_final?(comment)
        disallow!
        return permission_action
      end

      super
    end
  end

  module CommentCell
    private

    def socfed_votes_closed?
      SocfedDebateEnd.votes_closed?(root_commentable)
    end

    # Signed-out renders are cached. Stock keys them on the comment, not the
    # debate, so a render from before the end would keep its vote buttons, and
    # a render from before a comment became a top comment would have no
    # "top comment" label.
    def cache_hash
      key = super
      return key unless socfed_votes_closed?

      [key, "socfed-votes-closed", options[:top_comment] ? 1 : 0].join(Decidim.cache_key_separator)
    end
  end

  def self.install!
    Decidim::Debates::Debate.prepend(Debate) unless Decidim::Debates::Debate <= Debate
    Decidim::Comments::VoteComment.prepend(VoteComment) unless Decidim::Comments::VoteComment <= VoteComment
    Decidim::Comments::DeleteComment.prepend(DeleteComment) unless Decidim::Comments::DeleteComment <= DeleteComment
    Decidim::Comments::UpdateComment.prepend(UpdateComment) unless Decidim::Comments::UpdateComment <= UpdateComment
    unless Decidim::Comments::Permissions <= CommentPermissions
      Decidim::Comments::Permissions.prepend(CommentPermissions)
    end
    Decidim::Comments::CommentCell.prepend(CommentCell) unless Decidim::Comments::CommentCell <= CommentCell
  end
end

Rails.application.config.to_prepare do
  SocfedDebateEnd.install!
end

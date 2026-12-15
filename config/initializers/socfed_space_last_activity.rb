# frozen_string_literal: true

# "Last activity" on a space's landing page shows what the viewer may see.
# Bead memberscharter-71d5c7.
#
# Stock Decidim::ParticipatorySpaceLastActivity (decidim-core 0.32.3) never passes
# current_user to Decidim::LastActivity, whose filter_spaces keeps only spaces
# visible_for(current_user). With no user, a private (restricted or transparent)
# space's own landing page shows no activity, even to its members. The home page
# block already passes current_user; this does the same for the space block.
# Signed-out viewers see what stock shows them.

Rails.application.config.to_prepare do
  Decidim::ParticipatorySpaceLastActivity.class_eval do
    def initialize(participatory_space, options = {})
      @participatory_space = participatory_space
      @organization = participatory_space&.organization
      @options = options
    end

    def query
      Decidim::LastActivity.new(organization, @options).query.where(participatory_space:)
    end
  end

  Decidim::ContentBlocks::ParticipatorySpaceLastActivityCell.class_eval do
    def activities_query
      @activities_query ||= Decidim::ParticipatorySpaceLastActivity.new(resource, current_user:).query
    end

    private

    def ordered_users_with_activities
      @ordered_users_with_activities ||=
        Decidim::ParticipatorySpaceLastActivity
        .new(resource, current_user:)
        .query
        .where.not(user: nil)
        .select("user_id, MAX(decidim_action_logs.created_at)")
        .group("user_id")
        .reorder("MAX(decidim_action_logs.created_at) DESC")
    end
  end
end

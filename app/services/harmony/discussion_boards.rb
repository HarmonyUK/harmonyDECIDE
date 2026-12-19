# frozen_string_literal: true

module Harmony
  # The debates boards a viewer can see, for the home page's Discussions block
  # (design doc-jw4, plan doc-9ma task 1).
  #
  # A board is a published debates component in a published space that the
  # viewer may open. Spaces with members follow Decidim's own visible_for rules,
  # as Decidim::LastActivity does; other spaces show only when public. Admins see
  # every space through visible_for, so the published filter matters for them.
  #
  # Hidden (moderated) debates are left out. Trashed debates are already left out
  # by acts_as_paranoid. A debate's activity time is its last comment, or when it
  # was posted if nobody has commented.
  class DiscussionBoards
    Board = Data.define(:component, :space, :open_count, :last_active_at, :latest_debate)

    ACTIVITY = Arel.sql("COALESCE(decidim_debates_debates.last_comment_at, decidim_debates_debates.created_at)")

    def initialize(organization:, user:)
      @organization = organization
      @user = user
    end

    # Boards ordered by activity, newest first; boards with no debates come last,
    # by component weight.
    def call
      boards = components.map { |component| board_for(component) }
      boards.each_with_index.sort_by do |board, index|
        active = board.last_active_at.present?
        [active ? 0 : 1, active ? -board.last_active_at.to_f : 0, index]
      end.map(&:first)
    end

    private

    attr_reader :organization, :user

    def components
      # visible: false is the admin's "Hide" action, which takes a board off the space's menu.
      Decidim::Component.published
                        .where(manifest_name: "debates", visible: true, participatory_space: visible_spaces)
                        .order(:weight, :id)
                        .includes(:participatory_space)
    end

    def visible_spaces
      Decidim.participatory_space_manifests.flat_map do |manifest|
        spaces = manifest.participatory_spaces.call(organization).published
        spaces = if spaces.klass.include?(Decidim::ParticipatorySpace::HasMembers)
                   spaces.visible_for(user)
                 else
                   spaces.public_spaces
                 end
        spaces.to_a
      end
    end

    def board_for(component)
      debates = Decidim::Debates::Debate.not_hidden.where(component:)
      latest = debates.order(ACTIVITY.desc, id: :desc).first

      Board.new(
        component:,
        space: component.participatory_space,
        open_count: debates.where.not(id: Decidim::Debates::Debate.closed.select(:id)).count,
        last_active_at: latest && (latest.last_comment_at || latest.created_at),
        latest_debate: latest
      )
    end
  end
end

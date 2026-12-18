# frozen_string_literal: true

module Harmony
  module ContentBlocks
    # Renders Harmony::DiscussionBoards on the home page (design doc-jw4). Renders
    # nothing when the viewer can see no boards.
    class DiscussionsCell < Decidim::ContentBlocks::BaseCell
      include ActionView::Helpers::DateHelper

      def show
        return if boards.empty?

        render
      end

      private

      def boards
        @boards ||= Harmony::DiscussionBoards.new(organization: current_organization, user: current_user).call
      end

      def router(board)
        Decidim::EngineRouter.main_proxy(board.component)
      end

      def board_path(board)
        router(board).root_path
      end

      def debate_path(debate)
        Decidim::ResourceLocatorPresenter.new(debate).path
      end

      # Offer "Start a discussion" only where the viewer could start one: creation
      # is on and they may take part in the space (Decidim::Debates::Permissions
      # #can_create_debate? also needs both). Anyone else gets "Go to the board".
      def creation_enabled?(board)
        board.component.current_settings.try(:creation_enabled) == true &&
          board.space.can_participate?(current_user)
      end

      def new_debate_path(board)
        router(board).new_debate_path
      end

      def activity_line(board)
        t("harmony.content_blocks.discussions.active", time_ago: time_ago_in_words(board.last_active_at))
      end
    end
  end
end

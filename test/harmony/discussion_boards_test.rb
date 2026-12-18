# frozen_string_literal: true

require "test_helper"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/assemblies/test/factories"
require "decidim/participatory_processes/test/factories"
require "decidim/debates/test/factories"

# Plan doc-9ma task 1: the debates boards a member can see, for the home page's
# Discussions block (design doc-jw4).
class DiscussionBoardsTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods

  setup do
    @organization = create(:organization)
    @user = create(:user, :confirmed, organization: @organization)

    @public_space = create(:assembly, organization: @organization)
    @board_a = create(:debates_component, :published, participatory_space: @public_space)
    @board_b = create(:debates_component, :published, participatory_space: @public_space)
    @unpublished_board = create(:debates_component, :unpublished, participatory_space: @public_space)

    @private_space = create(:assembly, :restricted, organization: @organization)
    @private_board = create(:debates_component, :published, participatory_space: @private_space)

    @unpublished_space = create(:assembly, :unpublished, organization: @organization)
    @board_in_unpublished_space = create(:debates_component, :published, participatory_space: @unpublished_space)
  end

  def boards_for(user)
    Harmony::DiscussionBoards.new(organization: @organization, user:).call
  end

  def board_ids_for(user)
    boards_for(user).map { |board| board.component.id }
  end

  test "lists published boards in published spaces the user can open" do
    assert_equal [@board_a.id, @board_b.id].sort, board_ids_for(@user).sort
  end

  test "a member of a private space sees its board" do
    create(:member, user: @user, participatory_space: @private_space)

    assert_includes board_ids_for(@user), @private_board.id
  end

  test "an admin does not see unpublished spaces or components" do
    admin = create(:user, :confirmed, :admin, organization: @organization)
    ids = board_ids_for(admin)

    assert_not_includes ids, @board_in_unpublished_space.id
    assert_not_includes ids, @unpublished_board.id
    assert_includes ids, @board_a.id
  end

  test "a signed-out viewer sees only public spaces" do
    assert_equal [@board_a.id, @board_b.id].sort, board_ids_for(nil).sort
  end

  test "counts open debates and leaves out closed, ended, hidden and deleted ones" do
    create(:debate, component: @board_a)
    create(:debate, :closed, component: @board_a)
    create(:debate, component: @board_a, start_time: 2.days.ago, end_time: 1.day.ago)
    create(:debate, :hidden, component: @board_a)
    create(:debate, component: @board_a).destroy # acts_as_paranoid: trashed, not removed

    board = boards_for(@user).find { |b| b.component == @board_a }
    assert_equal 1, board.open_count
  end

  test "the latest debate is the one with the newest activity" do
    commented = create(:debate, component: @board_a, created_at: 3.days.ago, last_comment_at: 1.hour.ago)
    create(:debate, component: @board_a, created_at: 1.day.ago)
    create(:debate, :hidden, component: @board_a, last_comment_at: 1.minute.ago)

    board = boards_for(@user).find { |b| b.component == @board_a }
    assert_equal commented, board.latest_debate
    assert_in_delta commented.last_comment_at.to_f, board.last_active_at.to_f, 1.0
  end

  test "orders boards by activity, empty boards last" do
    board_c = create(:debates_component, :published, participatory_space: @public_space)
    create(:debate, component: @board_b, created_at: 1.week.ago)
    create(:debate, component: board_c, created_at: 1.hour.ago)

    assert_equal [board_c.id, @board_b.id, @board_a.id], board_ids_for(@user)
  end

  test "an empty board has no activity and no latest debate" do
    board = boards_for(@user).find { |b| b.component == @board_a }

    assert_equal 0, board.open_count
    assert_nil board.last_active_at
    assert_nil board.latest_debate
    assert_equal @public_space, board.space
  end

  test "a board the admin hid from the space menu is left out" do
    @board_b.update!(visible: false)

    assert_equal [@board_a.id], board_ids_for(@user)
  end
end

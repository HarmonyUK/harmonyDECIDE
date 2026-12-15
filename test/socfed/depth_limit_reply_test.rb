# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/assemblies/test/factories"
require "decidim/debates/test/factories"
require "decidim/comments/test/factories"

# config/initializers/socfed_depth_limit_reply.rb on Decidim 0.32. Stock 0.32
# hides Reply from people who cannot take part in the space (a non-member of a
# transparent assembly). The Reply shown at the depth limit must follow that.
class DepthLimitReplyTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods
  include Devise::Test::IntegrationHelpers

  setup do
    @organization = create(:organization, host: "www.example.com")
    @assembly = create(:assembly, :published, :transparent, organization: @organization)
    component = create(:debates_component, :published, participatory_space: @assembly)
    @debate = create(:debate, component:)
    parent = nil
    4.times do
      parent = create(:comment, commentable: parent || @debate, root_commentable: @debate)
    end
    @deepest = parent
  end

  def reply_panels
    get "#{Decidim::ResourceLocatorPresenter.new(@debate).path}?commentId=#{@deepest.id}"
    assert_response :success
    assert_includes response.body, "comment_#{@deepest.id}"
    response.body.scan("data-additional-reply").size
  end

  test "a member of the transparent assembly can reply at the depth limit" do
    user = create(:user, :confirmed, organization: @organization)
    create(:member, user:, participatory_space: @assembly)
    sign_in user, scope: :user

    assert_operator reply_panels, :>=, 1
  end

  test "a non-member gets no Reply anywhere, the depth limit included" do
    sign_in create(:user, :confirmed, organization: @organization), scope: :user

    assert_equal 0, reply_panels
  end
end

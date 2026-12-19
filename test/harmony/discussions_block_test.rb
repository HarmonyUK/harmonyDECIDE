# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/assemblies/test/factories"
require "decidim/debates/test/factories"

# Plan doc-9ma task 2: the Discussions block on the home page (design doc-jw4).
class DiscussionsBlockTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods
  include Devise::Test::IntegrationHelpers

  setup do
    @organization = create(:organization, host: "www.example.com", available_locales: [:en], default_locale: :en)
    @forum = create(:assembly, :published, organization: @organization)
    create(:content_block, organization: @organization, scope_name: :homepage, manifest_name: :harmony_discussions,
                           weight: 1, published_at: Time.current)
    sign_in create(:user, :confirmed, organization: @organization), scope: :user
  end

  def board(name, space: @forum, creation_enabled: false)
    create(:debates_component, :published, participatory_space: space, name: { "en" => name },
                                           default_step_settings: { creation_enabled: })
  end

  def home_page
    get "/en/"
    assert_response :success
  end

  test "the home page shows a row for each board with its latest debate" do
    busy = board("Branch building")
    board("Policy")
    debate = create(:debate, component: busy, title: { "en" => "Branch meetings" })

    home_page

    assert_select "h2.home__section-title", text: "Discussions", count: 1
    assert_select ".harmony-discussions__row", 2
    assert_select ".harmony-discussions__row a[href='#{Decidim::ResourceLocatorPresenter.new(debate).path}']",
                  text: "Branch meetings"
    assert_select ".harmony-discussions__row", text: /1 open/
  end

  test "an empty board shows a start link when creation is enabled" do
    empty = board("Branch building", creation_enabled: true)

    home_page

    assert_select ".harmony-discussions__row", text: /No discussions yet/
    assert_select ".harmony-discussions__row a[href='#{Decidim::EngineRouter.main_proxy(empty).new_debate_path}']",
                  text: "Start a discussion"
  end

  test "an empty board links to the board when creation is disabled" do
    empty = board("Branch building")

    home_page

    assert_select ".harmony-discussions__row a[href='#{Decidim::EngineRouter.main_proxy(empty).root_path}']",
                  text: "Go to the board"
    assert_select "a", text: "Start a discussion", count: 0
  end

  test "the block renders nothing when there are no boards" do
    home_page

    assert_select "h2.home__section-title", text: "Discussions", count: 0
  end

  test "a private space's board is not shown to a non-member" do
    board("Branch building")
    board("Secret plans", space: create(:assembly, :published, :restricted, organization: @organization))

    home_page

    assert_select ".harmony-discussions__row", text: /Branch building/
    assert_not_includes response.body, "Secret plans"
  end

  test "a non-member of a transparent space is not offered a start link" do
    transparent = create(:assembly, :published, :transparent, organization: @organization)
    empty = board("Open book", space: transparent, creation_enabled: true)

    home_page

    assert_select ".harmony-discussions__row a[href='#{Decidim::EngineRouter.main_proxy(empty).root_path}']",
                  text: "Go to the board"
    assert_select "a", text: "Start a discussion", count: 0
  end
end

# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/assemblies/test/factories"

# Plan doc-9ma task 3: the order of the home page blocks (design doc-jw4).
class HomepageLayoutTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods

  LAYOUT = %w(hero highlighted_processes harmony_discussions upcoming_meetings
              highlighted_assemblies last_activity footer_sub_hero).freeze

  setup do
    @organization = create(:organization)
    Harmony::NewSpaces.new(organization: @organization).call
    %w(hero sub_hero highlighted_processes last_activity stats footer_sub_hero).each_with_index do |name, index|
      create(:content_block, organization: @organization, scope_name: :homepage, manifest_name: name,
                             weight: index + 1, published_at: Time.current)
    end
    create(:content_block, organization: @organization, scope_name: :homepage,
                           manifest_name: :highlighted_content_banner, published_at: nil)
    @other_assembly = create(:assembly, organization: @organization, promoted: false)
  end

  def arrange
    Harmony::HomepageLayout.new(organization: @organization).call
  end

  def homepage_blocks
    Decidim::ContentBlock.where(organization: @organization, scope_name: :homepage)
  end

  def hero
    homepage_blocks.find_by!(manifest_name: "hero")
  end

  def space(klass, slug)
    klass.find_by!(organization: @organization, slug:)
  end

  test "publishes the blocks in order and removes stats and sub hero" do
    result = arrange

    assert_equal LAYOUT, homepage_blocks.published.order(:weight).map(&:manifest_name)
    assert_equal LAYOUT, result[:published]
    assert_equal %w(stats sub_hero), result[:removed].sort
    assert_not homepage_blocks.exists?(manifest_name: %w(stats sub_hero))
    banner = homepage_blocks.find_by!(manifest_name: "highlighted_content_banner")
    assert_nil banner.published_at
  end

  test "promotes the general forum and volunteers" do
    arrange

    assert space(Decidim::Assembly, "forum").promoted?
    assert space(Decidim::Assembly, "volunteers").promoted?
    assert_not @other_assembly.reload.promoted?
  end

  test "the hero button goes to the forum until the refounding is published" do
    space(Decidim::Assembly, "forum").update!(published_at: Time.current)
    arrange
    forum_path = Decidim::ResourceLocatorPresenter.new(space(Decidim::Assembly, "forum")).path
    assert_equal forum_path, hero.settings.cta_button_path["en"]

    process = space(Decidim::ParticipatoryProcess, "refounding")
    process.update!(published_at: Time.current)
    arrange
    assert_equal Decidim::ResourceLocatorPresenter.new(process).path, hero.reload.settings.cta_button_path["en"]
  end

  test "a second run changes nothing and keeps the hero text" do
    hero.update!(settings: hero.read_attribute(:settings).to_h.merge("welcome_text" => { "en" => "Welcome back" }))
    arrange
    count = homepage_blocks.count

    arrange

    assert_equal count, homepage_blocks.count
    assert_equal "Welcome back", hero.reload.settings.welcome_text["en"]
    assert_equal LAYOUT, homepage_blocks.published.order(:weight).map(&:manifest_name)
  end

  test "the hero button is left alone while neither space is published" do
    arrange

    assert_nil hero.reload.settings.cta_button_path["en"].presence
  end

  test "the hero button moves on a hero saved through the admin form" do
    space(Decidim::Assembly, "forum").update!(published_at: Time.current)
    # The admin form stores one key per locale beside the hash key, as Decidim's
    # settings schema writes them.
    hero.update!(settings: { "cta_button_path" => { "en" => "/old" }, "cta_button_path_en" => "/old",
                             "welcome_text" => { "en" => "Welcome back" }, "welcome_text_en" => "Welcome back" })

    arrange

    assert_equal Decidim::ResourceLocatorPresenter.new(space(Decidim::Assembly, "forum")).path,
                 hero.reload.settings.cta_button_path["en"]
    assert_equal "Welcome back", hero.settings.welcome_text["en"]
  end
end

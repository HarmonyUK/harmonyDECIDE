# frozen_string_literal: true

require "test_helper"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# Plan doc-njn task 10: the refounding process, the volunteer group, and the general forum.
class NewSpacesTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods

  PLACEHOLDER = "[PLACEHOLDER: description from the refounding group]"

  setup do
    @organization = create(:organization)
  end

  def landing_blocks(scope_name, space)
    Decidim::ContentBlock.where(organization: @organization, scope_name:, scoped_resource_id: space.id)
  end

  test "creates one unpublished process and two unpublished assemblies with no components" do
    result = Harmony::NewSpaces.new(organization: @organization).call
    assert_equal({ created: 3 }, result)

    process = Decidim::ParticipatoryProcess.find_by!(organization: @organization, slug: "refounding")
    volunteers = Decidim::Assembly.find_by!(organization: @organization, slug: "volunteers")
    forum = Decidim::Assembly.find_by!(organization: @organization, slug: "forum")

    assert_equal "Refounding Harmony", process.title["en"]
    assert_equal "Volunteers", volunteers.title["en"]
    assert_equal "General forum", forum.title["en"]

    [process, volunteers, forum].each do |space|
      assert_not space.published?, "#{space.slug} should be unpublished"
      assert_equal 0, space.components.count
      assert_includes space.description["en"], PLACEHOLDER
    end

    assert_equal 1, process.steps.count
    assert process.steps.first.active?
    assert landing_blocks("participatory_process_homepage", process).exists?
    assert landing_blocks("assembly_homepage", forum).exists?
  end

  test "a second run creates nothing" do
    Harmony::NewSpaces.new(organization: @organization).call
    blocks = Decidim::ContentBlock.where(organization: @organization).count

    assert_equal({ created: 0 }, Harmony::NewSpaces.new(organization: @organization).call)
    assert_equal 1, Decidim::ParticipatoryProcess.where(organization: @organization).count
    assert_equal 2, Decidim::Assembly.where(organization: @organization).count
    assert_equal 1, Decidim::ParticipatoryProcess.find_by!(organization: @organization, slug: "refounding").steps.count
    assert_equal blocks, Decidim::ContentBlock.where(organization: @organization).count
  end

  test "a second run leaves an admin's later edits alone" do
    Harmony::NewSpaces.new(organization: @organization).call
    forum = Decidim::Assembly.find_by!(organization: @organization, slug: "forum")
    forum.update!(title: { "en" => "Members' forum" }, published_at: Time.current)

    Harmony::NewSpaces.new(organization: @organization).call
    forum.reload
    assert_equal "Members' forum", forum.title["en"]
    assert forum.published?
  end
end

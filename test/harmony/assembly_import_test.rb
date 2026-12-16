# frozen_string_literal: true

require "test_helper"
require "digest"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# Plan doc-njn task 9: recreate Harmony's assemblies from the old install's export.
class AssemblyImportTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods

  FIXTURE_DIR = Rails.root.join("test/fixtures/files/harmony_assemblies")

  setup do
    @organization = create(:organization)
    @import = Harmony::AssemblyImport.new(
      organization: @organization,
      json_path: FIXTURE_DIR.join("assemblies.json").to_s,
      images_dir: FIXTURE_DIR.join("images").to_s
    )
  end

  test "creates the tree with privacy, publication and the hero image" do
    result = @import.call

    assert_equal({ created: 3, updated: 0 }, result)
    assemblies = Decidim::Assembly.where(organization: @organization)
    assert_equal 3, assemblies.count

    parent = assemblies.find_by!(slug: "parent-assembly")
    child = assemblies.find_by!(slug: "child-assembly")
    hidden = assemblies.find_by!(slug: "private-assembly")

    assert_equal parent, child.parent
    assert_nil parent.parent
    assert_equal "#{parent.id}.#{child.id}", child.reload.parents_path
    assert_equal "Child Assembly", child.title["en"]
    assert_equal 2, child.weight

    assert child.published?
    assert child.open?
    assert_not hidden.published?
    assert hidden.restricted?
    assert hidden.has_members?
    assert_equal 0, hidden.components.count

    assert parent.hero_image.attached?
    expected = Digest::MD5.base64digest(File.binread(FIXTURE_DIR.join("images/parent-logo.png")))
    assert_equal expected, parent.hero_image.blob.checksum
    assert_not hidden.hero_image.attached?
  end

  test "a second run changes nothing" do
    @import.call
    first_ids = Decidim::Assembly.where(organization: @organization).order(:id).pluck(:id)

    assert_equal({ created: 0, updated: 0 }, @import.call)
    assert_equal first_ids, Decidim::Assembly.where(organization: @organization).order(:id).pluck(:id)
    attachments = ActiveStorage::Attachment.where(record_type: "Decidim::Assembly", record_id: first_ids, name: "hero_image")
    assert_equal 2, attachments.count
  end

  test "verify is empty when the database matches and names a changed assembly" do
    @import.call
    assert_equal [], @import.verify

    child = Decidim::Assembly.find_by!(organization: @organization, slug: "child-assembly")
    child.update!(title: { "en" => "Renamed" })

    differences = @import.verify
    assert_equal 1, differences.size
    assert_includes differences.first, "child-assembly"
  end

  test "verify reports a missing assembly and a missing hero image" do
    @import.call
    parent = Decidim::Assembly.find_by!(organization: @organization, slug: "parent-assembly")
    parent.hero_image.purge
    Decidim::Assembly.find_by!(organization: @organization, slug: "private-assembly").destroy!

    differences = @import.verify
    assert(differences.any? { |line| line.include?("private-assembly") })
    assert(differences.any? { |line| line.include?("parent-assembly") && line.include?("hero_image") })
  end

  def landing_blocks(assembly)
    Decidim::ContentBlock.where(organization: @organization, scope_name: "assembly_homepage", scoped_resource_id: assembly.id)
                         .order(:weight)
  end

  test "creates each assembly's landing page blocks, published, in order, with their settings" do
    @import.call
    parent = Decidim::Assembly.find_by!(organization: @organization, slug: "parent-assembly")
    child = Decidim::Assembly.find_by!(organization: @organization, slug: "child-assembly")

    assert_equal %w(hero main_data metadata), landing_blocks(child).map(&:manifest_name)
    assert_equal %w(hero main_data related_assemblies metadata), landing_blocks(parent).map(&:manifest_name)
    assert(landing_blocks(parent).all?(&:published?))
    related = landing_blocks(parent).find_by!(manifest_name: "related_assemblies")
    assert_equal({ "max_results" => "3" }, related[:settings])
  end

  test "a second run adds no landing page blocks" do
    @import.call
    count = Decidim::ContentBlock.where(organization: @organization, scope_name: "assembly_homepage").count
    assert_equal 10, count

    assert_equal({ created: 0, updated: 0 }, @import.call)
    assert_equal count, Decidim::ContentBlock.where(organization: @organization, scope_name: "assembly_homepage").count
  end

  test "verify names an assembly whose landing page block is missing" do
    @import.call
    parent = Decidim::Assembly.find_by!(organization: @organization, slug: "parent-assembly")
    landing_blocks(parent).find_by!(manifest_name: "related_assemblies").destroy!

    differences = @import.verify
    assert_equal 1, differences.size
    assert_includes differences.first, "parent-assembly"
    assert_includes differences.first, "related_assemblies"
  end

  test "verify ignores assemblies that are not in the export, such as the refounding's new spaces" do
    @import.call
    Harmony::NewSpaces.new(organization: @organization).call

    assert_equal [], @import.verify
  end
end

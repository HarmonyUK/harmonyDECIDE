# frozen_string_literal: true

require "digest"
require "json"

module Harmony
  # Recreates Harmony's assemblies from the old install's export (plan doc-njn task 9):
  # the tree, titles, descriptions, publication, privacy, and hero images, with no
  # components and no content. Keyed on slug, so a second run changes nothing.
  #
  # Each assembly's landing page blocks (content_blocks: manifest name and settings, in
  # page order) are created published; blocks an admin adds later are left alone.
  #
  # The export (scripts/export-harmony-assemblies.rb in harmony-ops) gives the 0.31
  # flags private_space and is_transparent. Decidim 0.32 uses access_mode instead:
  # not private -> open; private and transparent -> transparent; private and not
  # transparent -> restricted.
  class AssemblyImport
    TRANSLATED_FIELDS = %w(title subtitle short_description description).freeze
    LANDING_SCOPE = "assembly_homepage"

    def initialize(organization:, json_path:, images_dir:)
      @organization = organization
      @entries = JSON.parse(File.read(json_path))
      @images_dir = images_dir
    end

    def call
      counts = { created: 0, updated: 0 }
      ordered_entries.each do |entry|
        assembly = Decidim::Assembly.find_or_initialize_by(organization: @organization, slug: entry.fetch("slug"))
        created = assembly.new_record?
        assembly.assign_attributes(attributes_for(entry, assembly))
        changed = assembly.changed?
        assembly.save! if changed
        image_changed = sync_hero_image(assembly, entry)
        blocks_changed = sync_content_blocks(assembly, entry)

        if created
          counts[:created] += 1
        elsif changed || image_changed || blocks_changed
          counts[:updated] += 1
        end
      end
      counts
    end

    # One line per difference between the database and the export; empty when they match.
    def verify
      differences = []
      by_slug = Decidim::Assembly.where(organization: @organization).index_by(&:slug)

      @entries.each do |entry|
        slug = entry.fetch("slug")
        assembly = by_slug[slug]
        if assembly.nil?
          differences << "#{slug}: missing"
          next
        end
        differences.concat(entry_differences(assembly, entry).map { |what| "#{slug}: #{what}" })
      end

      (by_slug.keys - @entries.map { |entry| entry.fetch("slug") }).sort.each do |slug|
        differences << "#{slug}: in the database but not in the export"
      end
      differences
    end

    private

    # Parents before children, whatever the order in the file.
    def ordered_entries
      by_slug = @entries.index_by { |entry| entry.fetch("slug") }
      ordered = []
      visit = lambda do |entry, trail|
        slug = entry.fetch("slug")
        return if ordered.include?(entry)
        raise ArgumentError, "cycle in parent_slug at #{slug}" if trail.include?(slug)

        parent_slug = entry["parent_slug"]
        if parent_slug
          parent = by_slug[parent_slug] || raise(ArgumentError, "#{slug}: parent #{parent_slug} is not in the export")
          visit.call(parent, trail + [slug])
        end
        ordered << entry
      end
      @entries.each { |entry| visit.call(entry, []) }
      ordered
    end

    def attributes_for(entry, assembly)
      attributes = TRANSLATED_FIELDS.index_with { |field| entry.fetch(field) || {} }
      attributes["parent"] = parent_for(entry)
      attributes["weight"] = entry.fetch("weight")
      attributes["access_mode"] = access_mode_for(entry)
      attributes["has_members"] = entry.fetch("private_space")
      attributes["published_at"] = entry.fetch("published") ? (assembly.published_at || Time.current) : nil
      # 0.32 keeps the old columns; keep them in step so nothing reads a stale value.
      attributes["private_space"] = entry.fetch("private_space") if assembly.has_attribute?(:private_space)
      attributes["is_transparent"] = entry.fetch("is_transparent") if assembly.has_attribute?(:is_transparent)
      attributes
    end

    def parent_for(entry)
      parent_slug = entry["parent_slug"]
      return nil if parent_slug.nil?

      Decidim::Assembly.find_by!(organization: @organization, slug: parent_slug)
    end

    def access_mode_for(entry)
      return "open" unless entry.fetch("private_space")

      entry.fetch("is_transparent") ? "transparent" : "restricted"
    end

    def image_path(entry)
      name = entry["hero_image"]
      return nil if name.nil?

      path = File.join(@images_dir, File.basename(name))
      raise ArgumentError, "#{entry.fetch("slug")}: hero image #{path} not found" unless File.file?(path)

      path
    end

    def image_checksum(path)
      Digest::MD5.base64digest(File.binread(path))
    end

    # Returns true when it attached, replaced, or removed the hero image.
    def sync_hero_image(assembly, entry)
      path = image_path(entry)
      attached = assembly.hero_image.attached?

      if path.nil?
        return false unless attached

        assembly.hero_image.purge
        return true
      end

      return false if attached && assembly.hero_image.blob.checksum == image_checksum(path)

      File.open(path, "rb") do |file|
        assembly.hero_image.attach(io: file, filename: File.basename(path))
      end
      assembly.save!
      true
    end

    def entry_differences(assembly, entry)
      field_differences(assembly, entry) + Array(hero_image_difference(assembly, entry)) +
        content_block_differences(assembly, entry)
    end

    def landing_block(assembly, manifest_name)
      Decidim::ContentBlock.find_or_initialize_by(organization: @organization, scope_name: LANDING_SCOPE,
                                                  scoped_resource_id: assembly.id, manifest_name:)
    end

    def wanted_blocks(entry)
      entry.fetch("content_blocks").each_with_index.map do |spec, index|
        name = spec.fetch("manifest_name")
        unless Decidim.content_blocks.for(LANDING_SCOPE).any? { |manifest| manifest.name.to_s == name }
          raise ArgumentError, "#{entry.fetch("slug")}: unknown landing page block #{name}"
        end

        { name:, weight: (index + 1) * 10, settings: spec.fetch("settings") }
      end
    end

    # Returns true when it created or changed a block.
    def sync_content_blocks(assembly, entry)
      wanted_blocks(entry).map do |wanted|
        block = landing_block(assembly, wanted[:name])
        block.weight = wanted[:weight]
        block[:settings] = wanted[:settings]
        block.published_at ||= Time.current
        next false unless block.changed?

        block.save!
        true
      end.any?
    end

    def content_block_differences(assembly, entry)
      wanted_blocks(entry).filter_map do |wanted|
        block = landing_block(assembly, wanted[:name])
        if block.new_record?
          "content block #{wanted[:name]} missing"
        elsif block.weight != wanted[:weight] || block[:settings] != wanted[:settings] || !block.published?
          "content block #{wanted[:name]} differs"
        end
      end
    end

    def field_differences(assembly, entry)
      expected = {
        "parent" => [assembly.parent&.slug, entry["parent_slug"]],
        "weight" => [assembly.weight, entry.fetch("weight")],
        "published" => [assembly.published?, entry.fetch("published")],
        "access_mode" => [assembly.access_mode, access_mode_for(entry)],
        "has_members" => [assembly.has_members, entry.fetch("private_space")]
      }
      TRANSLATED_FIELDS.each { |field| expected[field] = [assembly.public_send(field), entry.fetch(field) || {}] }
      expected.reject { |_name, (actual, wanted)| actual == wanted }.keys
    end

    def hero_image_difference(assembly, entry)
      path = image_path(entry)
      attached = assembly.hero_image.attached?
      return (attached ? "hero_image (should have none)" : nil) if path.nil?
      return "hero_image missing" unless attached

      "hero_image differs" unless assembly.hero_image.blob.checksum == image_checksum(path)
    end
  end
end

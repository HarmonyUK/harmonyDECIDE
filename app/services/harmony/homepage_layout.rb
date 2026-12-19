# frozen_string_literal: true

module Harmony
  # Puts the home page blocks in the order of design doc-jw4 (plan doc-9ma
  # task 3). Safe to run again: it reuses blocks that exist, never creates a
  # second block of one kind, and never changes the hero's text. Blocks it does
  # not name are left as they are.
  class HomepageLayout
    LAYOUT = %w(hero highlighted_processes harmony_discussions upcoming_meetings
                highlighted_assemblies last_activity footer_sub_hero).freeze
    REMOVED = %w(stats sub_hero).freeze
    PROMOTED_ASSEMBLIES = %w(forum volunteers).freeze
    REFOUNDING_PROCESS = "refounding"
    FORUM_ASSEMBLY = "forum"

    def initialize(organization:)
      @organization = organization
    end

    # Returns { published: [manifest names in order], removed: [manifest names deleted] }.
    def call
      ActiveRecord::Base.transaction do
        removed = remove_blocks
        LAYOUT.each_with_index { |name, index| place(name, index + 1) }
        promote_assemblies
        point_hero_button
        { published: LAYOUT.dup, removed: }
      end
    end

    private

    attr_reader :organization

    def homepage_blocks
      Decidim::ContentBlock.where(organization:, scope_name: "homepage")
    end

    def remove_blocks
      blocks = homepage_blocks.where(manifest_name: REMOVED)
      names = blocks.map(&:manifest_name).uniq.sort
      blocks.destroy_all
      names
    end

    def place(name, weight)
      block = homepage_blocks.find_by(manifest_name: name) ||
              Decidim::ContentBlock.new(organization:, scope_name: "homepage", manifest_name: name)
      block.weight = weight
      block.published_at ||= Time.current
      block.save!
    end

    def promote_assemblies
      Decidim::Assembly.where(organization:, slug: PROMOTED_ASSEMBLIES).find_each do |assembly|
        assembly.update!(promoted: true) unless assembly.promoted?
      end
    end

    # The hero button goes to Refounding Harmony once it is published, and to the
    # General Forum until then. If neither is published, the button is left as it
    # is. Only cta_button_path changes.
    #
    # The admin form stores a translated setting twice: as a hash and as one key
    # per locale (cta_button_path_en). On read the per-locale keys win, so both
    # forms are written.
    def point_hero_button
      target = hero_target
      return unless target

      hero = homepage_blocks.find_by!(manifest_name: "hero")
      path = Decidim::ResourceLocatorPresenter.new(target).path
      locales = (Decidim.available_locales.map(&:to_s) | organization.available_locales.map(&:to_s))
      settings = (hero.read_attribute(:settings) || {}).to_h
      settings["cta_button_path"] = locales.index_with { path }
      locales.each { |locale| settings["cta_button_path_#{locale.gsub("-", "__")}"] = path }
      hero.update!(settings:)
    end

    def hero_target
      process = Decidim::ParticipatoryProcess.find_by(organization:, slug: REFOUNDING_PROCESS)
      return process if process&.published?

      forum = Decidim::Assembly.find_by(organization:, slug: FORUM_ASSEMBLY)
      forum if forum&.published?
    end
  end
end

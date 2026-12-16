# frozen_string_literal: true

module Harmony
  # Creates the three spaces the refounding starts with (plan doc-njn task 10): the
  # refounding process, the volunteer group, and the general forum. Each is
  # unpublished, open, with no components, and a placeholder description for the
  # refounding group to replace. Like Decidim's admin create commands, it adds the
  # default landing page blocks and, for the process, one active step.
  #
  # Keyed on slug: a space that already exists is left as it is, so a second run
  # neither duplicates a space nor undoes an admin's edits.
  class NewSpaces
    PLACEHOLDER = "[PLACEHOLDER: description from the refounding group]"

    PROCESSES = [{ slug: "refounding", title: "Refounding Harmony" }].freeze
    ASSEMBLIES = [
      { slug: "volunteers", title: "Volunteers" },
      { slug: "forum", title: "General forum" }
    ].freeze

    def initialize(organization:)
      @organization = organization
    end

    def call
      created = PROCESSES.count { |space| create_process(space) } +
                ASSEMBLIES.count { |space| create_assembly(space) }
      { created: }
    end

    private

    def text_fields(title)
      {
        title: { "en" => title },
        subtitle: { "en" => "" },
        short_description: { "en" => "<p>#{PLACEHOLDER}</p>" },
        description: { "en" => "<p>#{PLACEHOLDER}</p>" }
      }
    end

    # Returns true when it created the process.
    def create_process(space)
      return false if Decidim::ParticipatoryProcess.exists?(organization: @organization, slug: space[:slug])

      ActiveRecord::Base.transaction do
        process = Decidim::ParticipatoryProcess.create!(organization: @organization, slug: space[:slug],
                                                        **text_fields(space[:title]))
        process.steps.create!(
          title: Decidim::TranslationsHelper.multi_translation("decidim.admin.participatory_process_steps.default_title",
                                                               @organization.available_locales),
          active: true
        )
        Decidim::ContentBlocksCreator.new(process).create_default!
      end
      true
    end

    # Returns true when it created the assembly.
    def create_assembly(space)
      return false if Decidim::Assembly.exists?(organization: @organization, slug: space[:slug])

      ActiveRecord::Base.transaction do
        assembly = Decidim::Assembly.create!(organization: @organization, slug: space[:slug],
                                             **text_fields(space[:title]))
        Decidim::ContentBlocksCreator.new(assembly).create_default!
      end
      true
    end
  end
end

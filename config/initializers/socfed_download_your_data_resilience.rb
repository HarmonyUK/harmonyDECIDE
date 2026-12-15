# frozen_string_literal: true

# Decidim::DownloadYourDataController#show builds a "what we hold about you"
# help table by instantiating each data type's exporter on the FIRST record
# of that type for the user (Csv#headers_without_locales ->
# serializer.new(collection.first).run). Decidim's own soft-deletes (of a
# component or a whole participatory space) do not cascade to child records,
# so a single orphaned resource -- pointing at a component/space that no
# longer resolves -- 500s the WHOLE page for whoever owns it, not just that
# one row.
#
# Confirmed in production 18 Sep 2026 (memberscharter-7b7e08): a 12 Jul
# sandbox-assembly teardown left orphaned proposals, survey responses and
# participatory-space-private-user rows behind. Each broke a different
# serializer in a different way (nil organization, nil comment, nil
# privatable_to) -- there is no single nil check that covers every future
# case, so the guard wraps the whole per-entity block: skip one entity's
# help definitions rather than take down the whole page when building them
# blows up for any reason.
Rails.application.config.to_prepare do
  Decidim::DownloadYourDataSerializers.singleton_class.prepend(Module.new do
    def help_definitions_for(user)
      export_format = "CSV"
      help_definition = {}

      data_entities.each do |object|
        klass = Object.const_get(object)
        entity = klass.model_name.route_key

        begin
          exporter = Decidim::Exporters.find_exporter(export_format).new(klass.user_collection(user), klass.export_serializer)
          headers = exporter.headers_without_locales
        rescue StandardError => e
          Rails.logger.error(
            "[socfed_download_your_data_resilience] skipping #{object} help definitions " \
            "for user #{user.id}: #{e.class}: #{e.message}"
          )
          next
        end

        help_definition[entity] = {}
        headers.each do |header|
          help_definition[entity][header] = begin
            I18n.t("decidim.open_data.help.#{entity}.#{header}")
          rescue StandardError
            I18n.t("decidim.download_your_data.help.#{entity}.#{header}")
          end
        end
      end

      help_definition
    end
  end)
end

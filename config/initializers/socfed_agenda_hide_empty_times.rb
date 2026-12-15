# frozen_string_literal: true

# SocFed: hide the "[HH:MM - HH:MM]" range on agenda items whose duration is
# not set (0 minutes) — stock Decidim renders a degenerate "[18:30 - 18:30]"
# for them. Items with a real duration keep their range. Zero-duration
# agendas (e.g. election meetings where timings can't be predicted) therefore
# show no times at all. Bead memberscharter-ee3510 has the related upstream
# form crash on blank durations.
#
# Upstream: decidim-meetings 0.31.5
# app/helpers/decidim/meetings/meetings_helper.rb#display_duration_agenda_items

Rails.application.config.to_prepare do
  Decidim::Meetings::MeetingsHelper.module_eval do
    unless method_defined?(:socfed_orig_display_duration_agenda_items)
      alias_method :socfed_orig_display_duration_agenda_items, :display_duration_agenda_items

      def display_duration_agenda_items(agenda_item_id, index, agenda_items_times)
        times = agenda_items_times[index]
        return "".html_safe if times && times[:start_time] == times[:end_time]

        socfed_orig_display_duration_agenda_items(agenda_item_id, index, agenda_items_times)
      end
    end
  end
end

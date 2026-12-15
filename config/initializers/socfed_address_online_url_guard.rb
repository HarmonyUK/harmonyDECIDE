# frozen_string_literal: true

# SocFed: do not render the "join online" link when a meeting is online but has
# no online_meeting_url. Stock Decidim::AddressCell#online_meeting_url calls
# URI::Parser#escape on the raw value, and escape(nil) raises
# NoMethodError (undefined method `gsub' for nil), 500-ing the whole meeting
# page. The admin form makes the URL mandatory for online meetings, so upstream
# never sees nil -- but meetings written directly (the 5 Sep volunteer-meeting
# backfill, bead memberscharter-4ffb24) can be online with no URL, and every
# one of those pages crashed.
#
# Meetings whose iframe_access_level is NULL were unaffected: nil falls through
# iframe_access_level_allowed_for_user? to has_registration_for?, which is
# false, so the link was never rendered. Do not rely on that -- guard the value
# we actually need instead.
#
# Upstream: decidim-core 0.31.5
# app/cells/decidim/address_cell.rb#display_online_meeting_url?

Rails.application.config.to_prepare do
  Decidim::AddressCell.class_eval do
    unless method_defined?(:socfed_orig_display_online_meeting_url?)
      alias_method :socfed_orig_display_online_meeting_url?, :display_online_meeting_url?

      def display_online_meeting_url?
        return false if model.respond_to?(:online_meeting_url) && model.online_meeting_url.blank?

        socfed_orig_display_online_meeting_url?
      end
    end
  end
end

# frozen_string_literal: true

# SocFed: new meetings default to "Open in new tab" + "Only signed-in
# participants" so the Join button actually appears from ten minutes before
# the start. Stock Decidim defaults iframe_embed_type to "none" in both the
# participant and the admin meeting forms, and OnlineMeetingCell#show returns
# nil for "none" -- so an online meeting whose creator left the select alone
# never shows its link at any time, and Meeting#live?'s start-10.minutes
# window never gets a chance to apply. the project lead's 29 Aug test meeting failed
# exactly this way (bead memberscharter-f82997).
#
# "open_in_new_tab" is the only correct value for Zoom: the two embed options
# fail embeddable_meeting_url validation for zoom.us URLs. Access level
# "signed_in" matches the forum, where every visitor who can see a meeting is
# already signed in; stock leaves it blank, and a NULL level falls through
# iframe_access_level_allowed_for_user? to "requires registration".
#
# Only the form DEFAULTS change. Both forms submit the select value
# explicitly, so a DB column default would never fire. An edit form is built
# from_model and keeps the stored value, so existing meetings are untouched,
# and anyone can still pick another option. In-person meetings carry the
# values harmlessly: meetings/_meeting.html.erb skips the link cell for them.
#
# Upstream: decidim-meetings 0.31.5
# app/forms/decidim/meetings/meeting_form.rb
# app/forms/decidim/meetings/admin/meeting_form.rb

Rails.application.config.to_prepare do
  [Decidim::Meetings::MeetingForm, Decidim::Meetings::Admin::MeetingForm].each do |form_class|
    form_class.class_eval do
      attribute :iframe_embed_type, String, default: "open_in_new_tab"
      attribute :iframe_access_level, String, default: "signed_in"
    end
  end
end

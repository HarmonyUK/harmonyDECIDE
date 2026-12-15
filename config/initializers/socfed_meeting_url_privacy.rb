# frozen_string_literal: true

# SocFed: a meeting's online URL (the Zoom link) reaches people only through
# the Join button, which Decidim shows from ten minutes before the start until
# the end (Meeting#live?). Bead memberscharter-e88feb.
#
# Why: supporters' meetings carry single-use Zoom links. A link visible days
# ahead can be copied and passed outside the group. Stock Decidim 0.31.5 hands
# the raw URL out in three places besides the Join button, at any time:
#
# 1. The date and location box (Decidim::AddressCell, address/online.erb)
#    prints it to anyone the meeting's iframe_access_level lets in. Seen on
#    meeting 96 (Supporters Meeting, 21 Oct 2026). The Join button sits right
#    below, so the box now never shows the URL (decided 13 Oct 2026).
# 2. The GraphQL API (MeetingType#online_meeting_url) returns it to anyone who
#    can see the meeting, signed-out visitors included: the access level is
#    never checked. On 13 Oct 2026 an anonymous POST to /api returned meeting
#    25's link and password. It now returns "" unless the Join button would
#    show for the same person at the same moment. The field is non-null, so ""
#    rather than nil.
# 3. The schema.org JSON-LD in every meeting page's HTML
#    (SchemaOrgEventMeetingSerializer#location_virtual) carries it for every
#    viewer. VirtualLocation.url now points at the meeting page instead.
#
# Unchanged: the Join button (OnlineMeetingCell) and the admin export. Open
# data also serialises the URL, but socfed_open_data_gate.rb closes it for
# org 6.
#
# Upstream:
#   decidim-core 0.32.3 app/cells/decidim/address_cell.rb
#   decidim-meetings 0.32.3 lib/decidim/api/meeting_type.rb
#   decidim-meetings 0.32.3 lib/decidim/meetings/schema_org_event_meeting_serializer.rb
#   decidim-meetings 0.32.3 app/cells/decidim/meetings/online_meeting_cell.rb (the rule copied below)
# Re-verify on every Decidim upgrade. 0.32 replaced the assembly's private_space and
# is_transparent with access_mode, and OnlineMeetingCell checks membership for every
# transparent assembly. The old columns are still in the table, so reading them
# raised no error: it just showed the link to everyone.
#
# Rollback: delete this file and restart app + sidekiq.
module SocfedMeetingUrlPrivacy
  # Mirrors OnlineMeetingCell#show plus the live? branch of its template: the
  # same people, in the same window, that see the Join button.
  def self.url_visible_to?(meeting, user)
    return false if meeting.iframe_embed_type_none?
    return false unless meeting.live?
    return false unless meeting.iframe_access_level_allowed_for_user?(user)

    space = meeting.participatory_space
    return true unless space.is_a?(Decidim::Assembly) && space.transparent?

    user&.admin? || space.users.include?(user)
  end

  module AddressCell
    def display_online_meeting_url?
      false
    end
  end

  module MeetingType
    def online_meeting_url
      return "" unless SocfedMeetingUrlPrivacy.url_visible_to?(object, context[:current_user])

      object.online_meeting_url.to_s
    end
  end

  module SchemaOrgSerializer
    private

    def location_virtual
      {
        "@type": "VirtualLocation",
        url: Decidim::ResourceLocatorPresenter.new(meeting).url
      }
    end
  end

  def self.install!
    [
      [Decidim::AddressCell, AddressCell],
      [Decidim::Meetings::MeetingType, MeetingType],
      [Decidim::Meetings::SchemaOrgEventMeetingSerializer, SchemaOrgSerializer]
    ].each do |target, patch|
      target.prepend(patch) unless target.ancestors.include?(patch)
    end
  end
end

Rails.application.config.to_prepare do
  SocfedMeetingUrlPrivacy.install!
end

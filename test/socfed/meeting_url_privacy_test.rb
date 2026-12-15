# frozen_string_literal: true

require "test_helper"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/assemblies/test/factories"
require "decidim/meetings/test/factories"

# config/initializers/socfed_meeting_url_privacy.rb on Decidim 0.32. Assemblies
# lost private_space? and is_transparent? in 0.32 (access_mode replaced them),
# and OnlineMeetingCell now checks membership for every transparent assembly.
class MeetingUrlPrivacyTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods

  setup do
    @organization = create(:organization)
    @member = create(:user, :confirmed, organization: @organization)
    @outsider = create(:user, :confirmed, organization: @organization)
  end

  def live_meeting(assembly)
    component = create(:meeting_component, :published, participatory_space: assembly)
    create(:meeting, :published, :online, :live, :embeddable, component:,
                                                              iframe_embed_type: :open_in_new_tab, iframe_access_level: :signed_in)
  end

  test "a transparent assembly shows the meeting link to its members only" do
    assembly = create(:assembly, :published, :transparent, organization: @organization)
    create(:member, user: @member, participatory_space: assembly)
    meeting = live_meeting(assembly)

    assert SocfedMeetingUrlPrivacy.url_visible_to?(meeting, @member)
    assert_not SocfedMeetingUrlPrivacy.url_visible_to?(meeting, @outsider)
  end

  test "an open assembly shows the meeting link to any signed-in person" do
    meeting = live_meeting(create(:assembly, :published, :open, organization: @organization))

    assert SocfedMeetingUrlPrivacy.url_visible_to?(meeting, @outsider)
    assert_not SocfedMeetingUrlPrivacy.url_visible_to?(meeting, nil)
  end
end

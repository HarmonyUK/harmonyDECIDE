# frozen_string_literal: true

require "test_helper"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# config/initializers/harmony_inactive_admins_exempt.rb (harmony-ops-df3418).
# Decidim's inactive participant deletion warns and then deletes every account that
# has not signed in for a year. Organisation admins must never be warned or deleted,
# so that the organisation cannot lose all its admins.
class InactiveAdminsExemptTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods
  include ActiveJob::TestHelper

  setup do
    @organization = create(:organization)
  end

  def inactive_user(admin:, days:, notification: nil, sent_days_ago: 8)
    user = create(:user, :confirmed, organization: @organization, admin: admin,
                                     created_at: days.days.ago, current_sign_in_at: days.days.ago)
    if notification
      user.update!(extended_data: { "inactivity_notification" => {
                     "notification_type" => notification, "sent_at" => sent_days_ago.days.ago
                   } })
    end
    user
  end

  def run_job
    # Mail jobs stay queued: rendering them needs the built assets.
    perform_enqueued_jobs(only: Decidim::ProcessInactiveParticipantJob) do
      Decidim::DeleteInactiveParticipantsJob.perform_now(@organization)
    end
  end

  test "an inactive admin gets no first warning, an inactive participant does" do
    admin = inactive_user(admin: true, days: 340)
    participant = inactive_user(admin: false, days: 340)

    run_job

    assert_equal "first", participant.reload.extended_data.dig("inactivity_notification", "notification_type")
    assert_nil admin.reload.extended_data["inactivity_notification"]
  end

  test "an inactive admin already warned twice is not deleted, a participant is" do
    admin = inactive_user(admin: true, days: 400, notification: "second")
    participant = inactive_user(admin: false, days: 400, notification: "second")

    run_job

    assert participant.reload.deleted?, "expected the inactive participant to be deleted"
    refute admin.reload.deleted?, "the inactive admin was deleted"
    assert admin.admin?
  end

  test "an inactive admin with a first warning gets no last warning" do
    # The last warning goes out 23 days after the first (30 - 7).
    admin = inactive_user(admin: true, days: 400, notification: "first", sent_days_ago: 24)
    participant = inactive_user(admin: false, days: 400, notification: "first", sent_days_ago: 24)

    run_job

    assert_equal "second", participant.reload.extended_data.dig("inactivity_notification", "notification_type")
    assert_equal "first", admin.reload.extended_data.dig("inactivity_notification", "notification_type")
  end
end

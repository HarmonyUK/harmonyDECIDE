# frozen_string_literal: true

require "test_helper"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# Plan doc-njn task 11: a plain test email that goes through the mailers queue,
# to prove queued mail is sent (and again after an SMTP key change).
class MailCheckMailerTest < ActionMailer::TestCase
  include FactoryBot::Syntax::Methods
  include ActiveJob::TestHelper

  setup do
    @organization = create(:organization, smtp_settings: { "from" => "Harmony test <decide@example.org>" })
  end

  test "builds a plain message to the address, from the organisation's sender" do
    mail = Harmony::MailCheckMailer.check(organization: @organization, to: "someone@example.org")

    assert_equal ["someone@example.org"], mail.to
    assert_equal ["decide@example.org"], mail.from
    assert_match(/mail check/i, mail.subject)
    assert_match "decide.harmonyuk.org", mail.body.to_s
  end

  test "deliver_later puts the message on the mailers queue" do
    assert_enqueued_with(job: ActionMailer::MailDeliveryJob, queue: "mailers") do
      Harmony::MailCheckMailer.check(organization: @organization, to: "someone@example.org").deliver_later
    end
  end
end

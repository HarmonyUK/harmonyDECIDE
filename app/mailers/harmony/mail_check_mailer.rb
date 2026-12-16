# frozen_string_literal: true

module Harmony
  # A plain test email (plan doc-njn task 11). Sent with deliver_later by
  # harmony:mail:check, it goes through the mailers queue and the organisation's
  # SMTP settings, like Decidim's own mail. Use it after changing the SMTP key.
  class MailCheckMailer < Decidim::ApplicationMailer
    def check(organization:, to:)
      @organization = organization
      mail(to:, subject: t(".subject"), content_type: "text/plain", body: t(".body"))
    end
  end
end

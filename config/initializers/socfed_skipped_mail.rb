# frozen_string_literal: true

# SocFed: a Decidim mailer action that decides not to send sends nothing.
#
# Bead memberscharter-457dd4.
#
# Upstream: decidim-core 0.31.5
#   app/mailers/decidim/application_mailer.rb          (#set_smtp, #set_from)
#   app/mailers/decidim/notifications_digest_mailer.rb (#digest_mail)
# and actionmailer 7.2 ActionMailer::Base (#process, #mail, NullMail).
# Still the same on decidim develop and release/0.31-stable (10 Oct 2026).
# Re-verify on every Decidim or Rails upgrade.
#
# Decidim::ApplicationMailer runs after_action :set_smtp and :set_from on
# every action, and both read `mail`. When the action skipped mail(), that
# read builds a real message with no recipient, so ActionMailer delivers it
# instead of a NullMail and SMTP raises "To address may not be blank".
# Sidekiq then retries the job for about three weeks. The daily digest does
# this whenever everything a member was notified about has since been
# binned or hidden (two jobs on 10 Oct 2026). NewsletterMailer (blank email)
# and SurveyConfirmationMailer (no responses) skip mail() the same way.
#
# @_mail_was_called is ActionMailer's own flag: #mail sets it, and #process
# swaps in NullMail when it is still false. Both callbacks now run only
# when the action built a message. Mail that is sent is unchanged.
#
# Verify with decidim-app/verify_decidim_emails.rb (checks_skipped_mail.rb).
module SocfedSkippedMail
  module CallbackGuard
    private

    def set_smtp
      return unless @_mail_was_called

      super
    end

    def set_from
      return unless @_mail_was_called

      super
    end
  end

  def self.install!
    target = Decidim::ApplicationMailer
    target.prepend(CallbackGuard) unless target.ancestors.include?(CallbackGuard)
  end
end

Rails.application.config.to_prepare { SocfedSkippedMail.install! }

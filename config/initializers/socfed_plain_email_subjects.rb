# frozen_string_literal: true

# SocFed: notification email subjects as plain text.
#
# Bead memberscharter-bf0393 (epic memberscharter-22a2ea, plan doc-fhm).
# Must ship with the 22a2ea wording, which names the item's title in more
# subjects than stock does.
#
# Upstream: decidim-core 0.31.5
#   app/mailers/decidim/notification_mailer.rb  (#event_received)
#   lib/decidim/events/base_event.rb            (#resource_title)
#   lib/decidim/events/simple_event.rb          (#email_subject)
#   app/presenters/decidim/user_presenter.rb    (#name)
# and rails-html-sanitizer's FullSanitizer (strip_tags) with Loofah.
# Re-verify on every Decidim or Rails upgrade.
#
# event_received passes the event's email_subject straight to mail(subject:).
# That string is built for HTML. resource_title, participatory_space_title
# and author names come from decidim_sanitize_translated, so "Tom & Jerry"
# arrives as "Tom &amp; Jerry" and a <b> the sanitiser allows stays in. The
# amendment events (amendable_title) and soft_deleted (resource_title) pass
# the title unsanitised, so its markup arrives raw. A subject is a
# plain-text header, and mail clients show all of that literally.
#
# This strips tags, then decodes entities, then collapses whitespace, so the
# subject reads as the title does in the HTML part of the same email.
# strip_tags parses the HTML (which decodes every entity, &eacute; too) and
# re-escapes & < > (quotes stay as they are), and CGI.unescapeHTML reverses
# those: the net effect is one decode. A title stored as "x &amp;lt; y" reads "x &lt; y", not
# "x < y". Apply it once only: it is not idempotent. Only the subject header
# changes; the HTML and text parts of the mail are untouched.
#
# Verify with decidim-app/verify_decidim_emails.rb (W8 in checks_wording.rb).
module SocfedPlainEmailSubjects
  def self.plain(subject)
    CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(subject.to_s)).squish
  end

  module MailerOverride
    def mail(headers = {}, &)
      key = [:subject, "subject"].find { |k| headers.key?(k) }
      headers = headers.merge(key => SocfedPlainEmailSubjects.plain(headers[key])) if key && headers[key]
      super(headers, &)
    end
  end

  def self.install!
    target = Decidim::NotificationMailer
    target.prepend(MailerOverride) unless target.ancestors.include?(MailerOverride)
  end
end

Rails.application.config.to_prepare { SocfedPlainEmailSubjects.install! }

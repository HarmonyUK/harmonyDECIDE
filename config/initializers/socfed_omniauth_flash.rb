# frozen_string_literal: true

# Keycloak sign-in messages. memberscharter-23b8cc.
#
# Stock Devise copy names the OmniAuth provider key, capitalised: "Successfully
# authenticated from Keycloakopenid account." on every sign-in, and "Could not
# authenticate you from Keycloakopenid because "<reason>"." when it fails. The
# organisation offers 14 locales and Decidim picks one from the browser's
# Accept-Language before sign-in, and decidim-core ships its own translation of both
# strings in 12 of them, so overriding the English text alone does not cover it.
# This changes the messages in code instead, decided 13 Oct 2026:
#
# - success (create's :ok and :invalid branches): no message. The finish-account notice
#   that SocfedOmniauthFinishAccount sets is then left in place on the :invalid branch,
#   where stock overwrote it.
# - failure from Devise's failure action (Keycloak or OmniAuth reported an error):
#   socfed.omniauth.sign_in_failed, under the flash key FAILED_KEY, not :alert. Devise
#   then redirects to /users/sign_in, and keycloak_redirect.rb shows the message there
#   with a Try again button instead of sending the browser straight back to Keycloak,
#   which with a live Keycloak session could cycle without end (memberscharter-501338).
#   Nothing is set when the person is already signed in (a failed callback in a second
#   tab). Devise's require_no_authentication drops the key on the way in any case; the
#   guard keeps it from depending on that.
#   The failure action skips the CSRF check. A Try again press with a stale token (the
#   page left open while another tab signed in, or the session ended) makes OmniAuth
#   call failure on that same POST, and the check there raised, giving a bare 422
#   instead of the page. failure only sets this message and redirects.
#   OmniAuth still logs the reason ("Authentication failure! <reason>") to its logger,
#   which is the container's STDOUT.
# - failure from create's :error branch (saving the account failed validation, which a
#   retry will not fix): socfed.omniauth.account_setup_failed, for this request only,
#   because the branch renders a page instead of redirecting. Stock kept it for the next
#   page as well. The finish-account notice ("You're signed in — one last step") is
#   removed there, because it contradicts the alert.
#
# Both keys are English only (config/locales/socfed_omniauth_flash.en.yml). I18n falls
# back to English for the other locales.
#
# Rollback: delete this file and the locale file, then restart the app. Never revert
# keycloak_redirect.rb's failure page (memberscharter-501338) without this file too:
# the message key would then ride through Keycloak and show after a later sign-in.
#
# Upgrade seams to re-check on any Decidim or Devise bump: the set_flash_message calls in
# Decidim::Devise::OmniauthRegistrationsController#create and
# Devise::OmniauthCallbacksController#failure, and that create still runs through
# action_missing (so action_name is the provider, never "failure").
#
# Verify: decidim-app/verify_omniauth_flash.rb and verify_omniauth_failure_page.rb in
# socfed-ops.
module SocfedOmniauthFlash
  # Read and cleared by SessionsController#redirect_to_keycloak (keycloak_redirect.rb).
  # If it reaches a page with the layout instead, Decidim shows it as an ordinary flash
  # box, so the value is the message itself.
  FAILED_KEY = :socfed_sign_in_failed

  private

  def set_flash_message(key, kind, options = {})
    case kind.to_s
    when "success"
      nil
    when "failure"
      if action_name == "failure"
        return if user_signed_in?

        flash[FAILED_KEY] = I18n.t("socfed.omniauth.sign_in_failed", default: "We couldn't sign you in. Please try again.")
      else
        flash.delete(:notice)
        flash.now[key] = I18n.t(
          "socfed.omniauth.account_setup_failed",
          default: "We couldn't finish setting up your account. Please contact us at %{contact_email}.",
          contact_email: ENV.fetch("HARMONY_CONTACT_EMAIL", "")
        )
      end
    else
      super
    end
  end
end

Rails.application.config.to_prepare do
  unless Decidim::Devise::OmniauthRegistrationsController.ancestors.include?(SocfedOmniauthFlash)
    Decidim::Devise::OmniauthRegistrationsController.prepend(SocfedOmniauthFlash)
  end
  Decidim::Devise::OmniauthRegistrationsController.skip_forgery_protection(only: :failure)
end

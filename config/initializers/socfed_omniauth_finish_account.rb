# frozen_string_literal: true

# First-login friction fixes (design doc-2rz, bead memberscharter-09f96b).
#
# 1. A visitor bounced off a gated page carries the "you need to log in and
#    authorize" alert into the OIDC callback; once Keycloak has authenticated
#    them it is stale, and on the "finish creating your account" form it reads
#    as a login failure.
# 2. Keycloak's preferred_username is the account email; seeding the public
#    handle from it published emails. Blanking it makes
#    Decidim::OmniauthRegistrationForm#normalized_nickname derive the handle
#    from the display name instead. The "@" test is deliberately loose: the
#    goal is "never publish anything email-shaped", and a false positive just
#    falls back to the name (or an empty form field the user fills in).
#
# The create override also serves the finish-form re-submission POST (no
# omniauth.auth env) - the deletions and notice are harmless there. On rare
# failure renders (e.g. email already registered) the notice co-displays with
# the alert; accepted as cosmetic (doc-y5j quality review, 13 Jul 2026).
#
# Copy: en.socfed.omniauth.finish_account_notice in config/locales/socfed.en.yml
# is canonical; the inline default is a fallback only.
#
# Upgrade seams to re-check on any Decidim bump: (1) create's flash handling -
# on(:invalid) sets a persisted :notice via set_flash_message; render-verified
# on 0.31.5 that the first-time path (add_tos_errors -> new_tos_fields) shows
# our notice; (2) the keys returned by user_params_from_oauth_hash.
module SocfedOmniauthFinishAccount
  def create
    flash.delete(:alert)
    flash.delete(:warning)
    flash.now[:notice] = I18n.t(
      "socfed.omniauth.finish_account_notice",
      default: "You're signed in — one last step: confirm your details below to finish creating your account."
    )
    super
  end

  private

  def user_params_from_oauth_hash
    result = super
    return result unless result

    result[:nickname] = nil if result[:nickname].to_s.include?("@")
    result[:name] = nil if result[:name].to_s.include?("@")
    result
  end
end

Rails.application.config.to_prepare do
  Decidim::Devise::OmniauthRegistrationsController.prepend(SocfedOmniauthFinishAccount)
end

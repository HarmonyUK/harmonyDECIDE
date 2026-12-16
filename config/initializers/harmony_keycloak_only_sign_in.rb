# frozen_string_literal: true

# Organisation users sign in through Keycloak only (realm HarmonyAuth), so that
# Keycloak's two-factor check cannot be skipped. harmony-ops-22e5e4.
#
# Registration mode "disabled" hides the password form, but on Decidim 0.32.3 it
# does not stop every other way to start a session. These did, until this file:
#
# 1. A password POST to /<locale>/users/sign_in. Warden runs the password strategy
#    from a before_action, before SessionsController#check_sign_in_enabled can refuse.
# 2. A password reset link, which sets a password and signs in. Decidim refuses it
#    only while registration is disabled.
# 3. An invitation link, which takes a password and signs in.
# 4. A confirmation link, which signs in (ConfirmationsController#after_confirmation_path_for).
# 5. Registration, in any mode but "disabled". It creates a password account, which a
#    later Keycloak sign-in with the same email links to. With unconfirmed access
#    allowed (DECIDIM_UNCONFIRMED_ACCESS_FOR), it also signs the new user in.
#
# These guards hold in every registration mode, so changing the mode in the admin
# panel does not reopen them. They apply to Decidim::User only. The /system admin
# (Decidim::System::Admin, its own Devise mapping) still signs in with a password,
# and API users (Decidim::Api::ApiUser) sign in with an API key, not a password.
#
# A user who has a password can still use it nowhere: setting one on the account
# page or at /change_password opens no session.
#
# Not covered here:
# - OAuth access tokens (scope "user") from Decidim's own OAuth provider act as a
#   session until they expire, and signing out does not revoke them. Minting one
#   needs a Keycloak session and an OAuth application; none is configured.
# - Ephemeral users: decidim-verifications signs them in directly
#   (AuthorizationsController#set_ephemeral_user). Only a verification workflow
#   registered with ephemeral: true reaches it; none is.
#
# Test: test/harmony/keycloak_only_sign_in_test.rb.
# Upgrade seams to re-check on any Decidim or Devise bump: the strategy class
# Devise::Strategies::DatabaseAuthenticatable, devise_invitable's
# allow_insecure_sign_in_after_accept, the sign_in call in
# Decidim::Devise::ConfirmationsController#after_confirmation_path_for, the
# sign_up call in Decidim::Devise::RegistrationsController#create, and the two
# "Not covered" paths above.
module HarmonyKeycloakOnlySignIn
  # 1. Warden skips a strategy whose valid? is false. Returning false before
  # authenticate! means the password is never checked, so wrong passwords do not
  # count towards Devise's lockout either: a stranger cannot lock a member out of
  # Keycloak sign-in by posting bad passwords for their email.
  module NoPasswordStrategy
    def valid?
      return false if mapping.to <= Decidim::User

      super
    end
  end

  # 2. Refuse the whole reset flow: the request form, the email, the link and the
  # new password. change_password and apply_password stay: they need a session
  # already, and a password set there opens no session.
  module NoPasswordReset
    def self.prepended(base)
      base.prepend_before_action :refuse_password_reset, only: [:new, :create, :edit, :update]
    end

    private

    def refuse_password_reset
      redirect_to new_user_session_path
    end
  end

  # 3. Accepting an invitation still works, so invited people keep their account,
  # but it takes no password and opens no session. Devise invitable then sends the
  # person to the sign-in page, which goes to Keycloak.
  module NoInvitationPassword
    private

    def update_resource_params
      super.except(:password, :password_confirmation)
    end
  end

  # 4. Confirm the account, then send the person to Keycloak instead of signing
  # them in. Replaces Decidim's method, which calls sign_in first.
  module NoConfirmationSignIn
    private

    def after_confirmation_path_for(_resource_name, _resource)
      new_user_session_path
    end
  end

  # 5. Refuse sign-up. The cancel action stays: it only clears OAuth session data.
  module NoRegistration
    def self.prepended(base)
      base.prepend_before_action :refuse_registration, only: [:new, :create]
    end

    private

    def refuse_registration
      redirect_to new_user_session_path
    end
  end
end

require "devise/strategies/database_authenticatable"
Devise::Strategies::DatabaseAuthenticatable.prepend(HarmonyKeycloakOnlySignIn::NoPasswordStrategy)

Rails.application.config.to_prepare do
  Decidim::User.allow_insecure_sign_in_after_accept = false
  Decidim::Devise::PasswordsController.prepend(HarmonyKeycloakOnlySignIn::NoPasswordReset)
  Decidim::Devise::InvitationsController.prepend(HarmonyKeycloakOnlySignIn::NoInvitationPassword)
  Decidim::Devise::ConfirmationsController.prepend(HarmonyKeycloakOnlySignIn::NoConfirmationSignIn)
  Decidim::Devise::RegistrationsController.prepend(HarmonyKeycloakOnlySignIn::NoRegistration)
end

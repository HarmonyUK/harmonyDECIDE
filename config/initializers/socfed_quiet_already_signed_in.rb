# frozen_string_literal: true

# A signed-in member who opens /users/sign_in is redirected to where they were going,
# with no "You are already signed in." alert. memberscharter-74f111.
#
# Devise's require_no_authentication (devise 4.9.4, devise_controller.rb:116) sets
# devise.failure.already_authenticated as a red alert and redirects to
# after_sign_in_path_for. Nothing is wrong when that happens, but members read the red
# alert as a failed sign-in (a member, proposal 509, 8 Oct 2026). This keeps the redirect
# and removes only that one alert. Any other alert is left alone, and so are the other
# Devise controllers (passwords, registrations, unlocks).
#
# Without the alert, landing on the last page they visited (or the homepage, if none is
# stored) instead of the page the link pointed at would be unexplained. Stock loses
# ?redirect_url= for a signed-in member: Decidim stores it in
# store_current_location, a before_action that runs after Devise's prepended
# require_no_authentication has already redirected. So it is stored first, with
# Decidim's own method (SafeRedirect keeps it on the organisation's host).
#
# Verify: decidim-app/verify_quiet_already_signed_in.rb in socfed-ops.
module SocfedQuietAlreadySignedIn
  private

  def require_no_authentication
    begin
      store_current_location
    rescue URI::InvalidURIError
      # A signed-in member with a malformed redirect_url falls back to the stored or
      # default path. (Signed out, Decidim's own before_action parses it again unrescued.)
      nil
    end
    super
    # Not gated on user_signed_in?: for a blocked account, after_sign_in_path_for signs
    # the user out and sets its own flash[:error], and the alert should go there too.
    return unless performed?

    # find_message is Devise's own lookup, so this matches in every locale and for the
    # resource-scoped key (devise.failure.user.already_authenticated) too.
    flash.delete(:alert) if flash[:alert] == find_message(:already_authenticated, scope: "devise.failure")
  end
end

Rails.application.config.to_prepare do
  unless Decidim::Devise::SessionsController.ancestors.include?(SocfedQuietAlreadySignedIn)
    Decidim::Devise::SessionsController.prepend(SocfedQuietAlreadySignedIn)
  end
end

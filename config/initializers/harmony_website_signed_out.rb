# frozen_string_literal: true

# GET /harmony/signed_out ends the Decidim session and goes to the website
# (harmony-ops-9644e7).
#
# Signing out starts at Decidim, goes through Keycloak and the website's
# /api/auth/signed-out, and can end here, so the website's sign-out also ends the
# Decidim session. Keycloak's post-logout redirect is a GET, so this is a GET. It can
# only sign the current user out and redirect: it takes no parameter and sets no
# location, so a link to it does nothing worse than sign someone out.
module Harmony
  # A plain controller, not Decidim's: it must not run Decidim's filters (terms of
  # service, tracking, locale redirects) before it signs the person out.
  class SignedOutController < ActionController::API
    def show
      sign_out(:user)
      redirect_to ENV.fetch("HARMONY_WEBSITE_URL"), allow_other_host: true
    end
  end
end

Rails.application.routes.prepend do
  get "/harmony/signed_out", to: "harmony/signed_out#show", as: :harmony_signed_out
end

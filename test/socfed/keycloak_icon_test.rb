# frozen_string_literal: true

require "test_helper"

# Decidim::OmniauthHelper#oauth_icon looks up "<provider>-fill". The
# organisation's own provider settings carry no icon, so the Keycloak button
# needs "keycloakopenid-fill" registered. Unregistered, development and test
# raise (the first-sign-in page gives a 500) and production draws the
# generic "other" icon.
class KeycloakIconTest < ActiveSupport::TestCase
  test "the Keycloak button icon is registered" do
    assert_equal "shield-keyhole-line", Decidim.icons.find("keycloakopenid-fill")[:icon]
  end
end

# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# config/initializers/socfed_keycloak_logout.rb on Devise 5, which calls
# respond_to_on_destroy(non_navigational_status:). Signing out must still end
# the Keycloak session through the logout form.
class KeycloakLogoutTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods
  include Devise::Test::IntegrationHelpers

  setup do
    enc = ->(value) { Decidim::AttributeEncryptor.encrypt(value) }
    @organization = create(:organization, host: "www.example.com", omniauth_settings: {
                             "omniauth_settings_keycloakopenid_enabled" => true,
                             "omniauth_settings_keycloakopenid_client_id" => enc.call("decidim-test"),
                             "omniauth_settings_keycloakopenid_client_secret" => enc.call("secret"),
                             "omniauth_settings_keycloakopenid_site" => enc.call("https://keycloak.example.org"),
                             "omniauth_settings_keycloakopenid_realm" => enc.call("HarmonyAuth"),
                             "omniauth_settings_keycloakopenid_base_url" => enc.call("/key")
                           })
    sign_in create(:user, :confirmed, organization: @organization), scope: :user
  end

  test "signing out posts to Keycloak's logout endpoint" do
    delete Decidim::Core::Engine.routes.url_helpers.destroy_user_session_path

    assert_response :success
    assert_includes response.body, 'action="https://keycloak.example.org/key/realms/HarmonyAuth/protocol/openid-connect/logout"'
    assert_includes response.body, 'name="client_id" value="decidim-test"'
  end

  test "a non-HTML sign-out gets an empty response" do
    delete Decidim::Core::Engine.routes.url_helpers.destroy_user_session_path, as: :json

    assert_response :no_content
  end

  # 0.32 puts the locale in the sign-out path (/en/users/sign_out), so the
  # hint cookie must be scoped to that path or the browser never sends it.
  test "the sign-in callback scopes the logout hint cookie to the sign-out path" do
    sign_out :user
    https! # the hint cookie is secure; Rails writes it only over HTTPS
    auth = OmniAuth::AuthHash.new(
      provider: "keycloakopenid", uid: "kc-subject-1",
      info: { name: "Kay Test", nickname: "kay", email: "kay@example.org" },
      extra: { id_token: "header.#{"p" * 900}.signature" }
    )

    post "/users/auth/keycloakopenid/callback", env: { "omniauth.auth" => auth }

    set_cookie = Array(response.headers["Set-Cookie"]).join("\n")
    hint = set_cookie.lines.map(&:strip).grep(/\Asocfed_kc_hint_en=[^;]/)
    assert_equal 1, hint.size, set_cookie
    assert_match %r{path=/en/users/sign_out(;|$)}i, hint.first
  end

  test "signing out passes the kept id token to Keycloak" do
    https!
    jar = ActionDispatch::Request.new(Rails.application.env_config.merge("rack.url_scheme" => "https")).cookie_jar
    jar.encrypted["socfed_kc_hint_en"] = "kept.id.token"
    cookies["socfed_kc_hint_en"] = jar["socfed_kc_hint_en"]

    delete Decidim::Core::Engine.routes.url_helpers.destroy_user_session_path(locale: "en")

    assert_includes response.body, 'name="id_token_hint" value="kept.id.token"'
  end
end

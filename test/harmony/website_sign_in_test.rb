# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# config/initializers/keycloak_redirect.rb, socfed_keycloak_logout.rb and
# harmony_website_signed_out.rb (harmony-ops-9644e7).
# Sign in goes to harmonyuk.org/login first, which gives the browser a Keycloak
# session. Back with from_website=1, Decidim submits its form to Keycloak, which
# signs the person in without asking. Sign-out ends at the website as well.
# OmniAuth is not mounted in the test environment (no providers are configured
# from secrets), so the failure action cannot be reached by a callback. This runs
# the controller's real failure action when a test marks the request.
module RunFailureWhenMarked
  def create
    return failure if request.env["test.run_failure"]

    super
  end

  def action_name
    request.env["test.run_failure"] ? "failure" : super
  end
end
Decidim::Devise::OmniauthRegistrationsController.prepend(RunFailureWhenMarked)

class WebsiteSignInTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods
  include Devise::Test::IntegrationHelpers

  WEBSITE = ENV.fetch("HARMONY_WEBSITE_URL") # set by test_helper.rb

  def routes
    Decidim::Core::Engine.routes.url_helpers
  end

  setup do
    enc = ->(value) { Decidim::AttributeEncryptor.encrypt(value) }
    @organization = create(:organization, host: "www.example.com", omniauth_settings: {
                             "omniauth_settings_keycloakopenid_enabled" => true,
                             "omniauth_settings_keycloakopenid_client_id" => enc.call("decidim-test"),
                             "omniauth_settings_keycloakopenid_client_secret" => enc.call("secret"),
                             "omniauth_settings_keycloakopenid_site" => enc.call("https://keycloak.example.org"),
                             "omniauth_settings_keycloakopenid_realm" => enc.call("HarmonyAuth")
                           })
  end

  test "Sign in goes to the website first" do
    get routes.new_user_session_path(locale: "en")

    assert_redirected_to %r{\Ahttps://harmonyuk\.test/login\?redirect_uri=https%3A%2F%2Fwww\.example\.com%2Fusers%2Fsign_in%3Ffrom_website%3D1\z}
  end

  test "back from the website, Sign in goes to Keycloak and not back to the website" do
    get routes.new_user_session_path(locale: "en", from_website: 1)

    assert_response :ok
    assert_includes response.body, "document.forms[0].submit()"
    assert_includes response.body, routes.user_keycloakopenid_omniauth_authorize_path
  end

  test "only from_website=1 counts as back from the website" do
    get routes.new_user_session_path(locale: "en", from_website: "yes")

    assert_response :redirect
    assert_match(%r{\Ahttps://harmonyuk\.test/login\?}, response.location)
  end

  test "a signed-in visitor is not sent to the website" do
    sign_in create(:user, :confirmed, organization: @organization), scope: :user

    get routes.new_user_session_path(locale: "en")

    assert_no_match(/harmonyuk\.test/, response.location.to_s)
  end

  # A failed sign-in redirects to /users/sign_in with the message in the flash.
  # The failure page comes first, so a failure never loops through the website.
  [{}, { from_website: 1 }].each do |extra|
    test "a sign-in failure still shows the failure page (#{extra.empty? ? 'without' : 'with'} from_website)" do
      check_failure_page(extra)
    end
  end

  def check_failure_page(extra)
    get "/users/auth/keycloakopenid/callback", env: {
      "test.run_failure" => true,
      "omniauth.error.type" => :invalid_credentials,
      "omniauth.error.strategy" => Struct.new(:name).new("keycloakopenid")
    }
    assert_response :redirect
    get routes.new_user_session_path(locale: "en", **extra)

    assert_response :ok
    assert_includes response.body, "Try again"
    assert_includes response.body, "sign you in. Please try again"
  end

  # A signed-in visitor is sent away from Sign in; a signed-out one goes to the website.
  test "signed_out ends the Decidim session and goes to the website" do
    sign_in create(:user, :confirmed, organization: @organization), scope: :user
    get routes.new_user_session_path(locale: "en")
    assert_no_match(/harmonyuk\.test/, response.location.to_s, "expected a signed-in session")

    get "/harmony/signed_out"

    assert_redirected_to WEBSITE
    get routes.new_user_session_path(locale: "en")
    assert_match(%r{\Ahttps://harmonyuk\.test/login\?}, response.location, "expected the Decidim session to have ended")
  end

  test "signed_out with no session still goes to the website" do
    get "/harmony/signed_out"

    assert_redirected_to WEBSITE
  end

  test "Log out ends at the website's signed-out page" do
    sign_in create(:user, :confirmed, organization: @organization), scope: :user

    delete routes.destroy_user_session_path(locale: "en")

    assert_response :success
    expected = "https://harmonyuk.test/api/auth/signed-out?next=https%3A%2F%2Fwww.example.com%2F"
    assert_includes response.body, %(name="post_logout_redirect_uri" value="#{expected}")
  end

  # Final review M5: a trailing slash on HARMONY_WEBSITE_URL must not give "//login".
  def with_website_url(value)
    saved = ENV.fetch("HARMONY_WEBSITE_URL", nil)
    ENV["HARMONY_WEBSITE_URL"] = value
    yield
  ensure
    ENV["HARMONY_WEBSITE_URL"] = saved
  end

  test "with a trailing slash on the website address, Sign in goes to /login, not //login" do
    with_website_url("https://harmonyuk.test/") do
      get routes.new_user_session_path(locale: "en")
    end

    assert_redirected_to %r{\Ahttps://harmonyuk\.test/login\?redirect_uri=}
  end

  test "with a trailing slash on the website address, signed_out goes to the website once" do
    with_website_url("https://harmonyuk.test//") do
      get "/harmony/signed_out"
    end

    assert_redirected_to "https://harmonyuk.test"
  end

  test "with a trailing slash on the website address, Log out ends at /api/auth/signed-out" do
    sign_in create(:user, :confirmed, organization: @organization), scope: :user

    with_website_url("https://harmonyuk.test/") do
      delete routes.destroy_user_session_path(locale: "en")
    end

    assert_response :success
    expected = "https://harmonyuk.test/api/auth/signed-out?next=https%3A%2F%2Fwww.example.com%2F"
    assert_includes response.body, %(name="post_logout_redirect_uri" value="#{expected}")
  end
end

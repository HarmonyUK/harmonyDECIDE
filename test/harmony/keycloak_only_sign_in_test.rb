# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/system/test/factories"

# config/initializers/harmony_keycloak_only_sign_in.rb (harmony-ops-22e5e4).
# Organisation users sign in through Keycloak only. A password, a reset link, an
# invitation link or a confirmation link must not start a session, whatever the
# organisation's registration mode. The /system admin still signs in with a password.
class KeycloakOnlySignInTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods

  PASSWORD = "Correct-horse-battery-staple-42"

  def routes
    Decidim::Core::Engine.routes.url_helpers
  end

  def organization_with(mode)
    enc = ->(value) { Decidim::AttributeEncryptor.encrypt(value) }
    create(:organization, host: "www.example.com", users_registration_mode: mode, omniauth_settings: {
             "omniauth_settings_keycloakopenid_enabled" => true,
             "omniauth_settings_keycloakopenid_client_id" => enc.call("decidim-test"),
             "omniauth_settings_keycloakopenid_client_secret" => enc.call("secret"),
             "omniauth_settings_keycloakopenid_site" => enc.call("https://keycloak.example.org"),
             "omniauth_settings_keycloakopenid_realm" => enc.call("HarmonyAuth")
           })
  end

  # The account page answers 200 only to a signed-in user.
  def assert_signed_in(expected)
    get routes.account_path(locale: "en")
    if expected
      assert_response :success, "expected a signed-in session"
    else
      assert_response :redirect, "expected no session, got #{response.status}"
    end
  end

  %w(disabled enabled).each do |mode|
    test "a correct password does not sign in (registration mode #{mode})" do
      organization = organization_with(mode)
      user = create(:user, :confirmed, organization:, password: PASSWORD, password_confirmation: PASSWORD)

      post routes.user_session_path(locale: "en"), params: { user: { email: user.email, password: PASSWORD } }

      assert_signed_in(false)
    end
  end

  # The guard stops the password check before it runs, so a stranger posting
  # wrong passwords cannot lock an account out of Keycloak sign-in too.
  test "a wrong password does not count towards locking the account" do
    organization = organization_with("disabled")
    user = create(:user, :confirmed, organization:, password: PASSWORD, password_confirmation: PASSWORD)

    post routes.user_session_path(locale: "en"), params: { user: { email: user.email, password: "wrong-password-123" } }

    assert_equal 0, user.reload.failed_attempts
  end

  # With unconfirmed access allowed, Decidim's sign-up signs the new user in at
  # once. Even without it, a password account could claim a member's email
  # before their first Keycloak sign-in links to it.
  test "registration creates no account and no session" do
    organization = organization_with("enabled")
    old = Decidim::User.allow_unconfirmed_access_for
    Decidim::User.allow_unconfirmed_access_for = 2.days

    post routes.user_registration_path(locale: "en"), params: {
      user: { sign_up_as: "user", name: "New Person", nickname: "newperson", email: "new@example.org",
              password: PASSWORD, password_confirmation: PASSWORD, tos_agreement: "1", newsletter: "0" }
    }

    assert_not Decidim::User.exists?(email: "new@example.org", organization:), "registration created an account"
    assert_signed_in(false)
  ensure
    Decidim::User.allow_unconfirmed_access_for = old
  end

  test "a password reset link neither sets a password nor signs in" do
    organization = organization_with("enabled")
    user = create(:user, :confirmed, organization:, password: PASSWORD, password_confirmation: PASSWORD)
    token = user.send(:set_reset_password_token)
    new_password = "Another-long-password-77"

    put routes.user_password_path(locale: "en"), params: {
      user: { reset_password_token: token, password: new_password, password_confirmation: new_password }
    }

    assert_not user.reload.valid_password?(new_password), "the reset set a password"
    assert_signed_in(false)
  end

  test "the reset request form is refused" do
    organization_with("enabled")

    get routes.new_user_password_path(locale: "en")

    assert_redirected_to routes.new_user_session_path(locale: "en")
  end

  test "accepting an invitation neither sets a password nor signs in" do
    organization = organization_with("disabled")
    invited = Decidim::User.new(email: "invited@example.org", name: "Invited Person", nickname: "invited",
                                organization:, tos_agreement: "1", accepted_tos_version: organization.tos_version)
    invited.skip_invitation = true
    invited.invite!
    token = invited.raw_invitation_token

    put routes.user_invitation_path(locale: "en"), params: {
      user: { invitation_token: token, nickname: "invited", tos_agreement: "1",
              password: PASSWORD, password_confirmation: PASSWORD }
    }

    invited.reload
    assert invited.invitation_accepted_at.present?, "the invitation was not accepted"
    assert_not invited.valid_password?(PASSWORD), "the invitation set a password"
    assert_signed_in(false)
  end

  test "a confirmation link confirms the account but does not sign in" do
    organization = organization_with("disabled")
    user = create(:user, organization:, password: PASSWORD, password_confirmation: PASSWORD)
    user.send_confirmation_instructions
    token = user.reload.confirmation_token

    get routes.user_confirmation_path(locale: "en", confirmation_token: token)

    assert user.reload.confirmed?, "the account was not confirmed"
    assert_signed_in(false)
  end

  # An existing member. A first Keycloak sign-in shows the "finish your account"
  # form before any session starts, so it cannot show a session here.
  test "Keycloak sign-in still signs in" do
    organization = organization_with("disabled")
    create(:user, :confirmed, organization:, email: "member@example.org")
    auth = OmniAuth::AuthHash.new(
      provider: "keycloakopenid", uid: "kc-subject-2",
      info: { name: "Kay Member", nickname: "kaymember", email: "member@example.org" }
    )

    post "/users/auth/keycloakopenid/callback", env: { "omniauth.auth" => auth }

    assert_signed_in(true)
  end

  test "the /system admin still signs in with a password" do
    organization_with("disabled")
    admin = create(:admin)

    post "/system/admins/sign_in", params: { admin: { email: admin.email, password: "decidim123456789" } }
    get "/system/"

    assert_response :success
  end
end

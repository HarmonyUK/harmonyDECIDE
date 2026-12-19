# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# Harmony does not use Decidim's newsletter. Consent to email is asked once, at
# sign-up on the website, so Decidim asks nothing about a newsletter: not on the
# first sign-in, not when an invitation is accepted, and not in notification
# settings. The overrides are in app/views/decidim/devise and
# app/views/decidim/notifications_settings.
class NoDecidimNewsletterTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods
  include Devise::Test::IntegrationHelpers

  def routes
    Decidim::Core::Engine.routes.url_helpers
  end

  setup do
    @organization = create(:organization, host: "www.example.com")
  end

  def first_sign_in_params(tos_agreement:)
    uid = "keycloak-user-1"
    {
      user: {
        provider: "keycloakopenid",
        uid:,
        oauth_signature: Decidim::OmniauthRegistrationForm.create_signature("keycloakopenid", uid),
        email: "first.sign.in@example.org",
        name: "First Sign In",
        nickname: "first_sign_in",
        tos_agreement: tos_agreement ? "1" : "0"
      }
    }
  end

  # Page bodies are long: name the text, not the whole page, when one fails.
  def assert_page_has(body, text)
    assert body.include?(text), "page should contain #{text.inspect}"
  end

  def refute_page_has(body, text)
    assert_not body.include?(text), "page should not contain #{text.inspect}"
  end

  def assert_no_newsletter(body)
    refute_page_has body, "newsletter"
    refute_page_has body, "Contact permission"
    refute_page_has body, "user-registration-form"
  end

  test "the first sign-in page asks for the terms and nothing about a newsletter" do
    post routes.omniauth_registrations_path, params: first_sign_in_params(tos_agreement: false)

    assert_page_has response.body, "user[tos_agreement]"
    assert_no_newsletter(response.body)
  end

  test "accepting the terms on the first sign-in creates the account with no newsletter" do
    assert_difference -> { Decidim::User.where(organization: @organization).count }, 1 do
      post routes.omniauth_registrations_path, params: first_sign_in_params(tos_agreement: true)
    end

    user = Decidim::User.find_by!(organization: @organization, email: "first.sign.in@example.org")
    assert_nil user.newsletter_notifications_at
    assert_response :redirect
  end

  test "the invitation page asks nothing about a newsletter" do
    user = create(:user, organization: @organization)
    user.invite!
    get routes.accept_user_invitation_path(invitation_token: user.raw_invitation_token, locale: "en")

    assert_response :ok
    assert_page_has response.body, "user[tos_agreement]"
    assert_no_newsletter(response.body)
  end

  test "notification settings have no newsletter switch" do
    sign_in create(:user, :confirmed, organization: @organization), scope: :user
    get routes.notifications_settings_path(locale: "en")

    assert_response :ok
    assert_page_has response.body, 'name="allow_public_contact"'
    refute_page_has response.body, "newsletter_notifications"
  end
end

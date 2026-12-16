# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"

# Harmony's theme (plan doc-njn task 12) overrides layouts/decidim/_logo and
# _logo_mobile to show the swallow mark beside the organisation's name.
class ThemeViewsTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods

  setup do
    @organization = create(:organization, host: "www.example.com", available_locales: [:en], default_locale: :en)
  end

  test "the header shows the swallow mark and the organisation's name" do
    get "/en/"

    assert_response :success
    name = @organization.name["en"]
    assert_select ".main-bar__logo-desktop a.harmony-logo img.harmony-logo__mark[alt='']", 1
    assert_select ".main-bar__logo-desktop a.harmony-logo .harmony-logo__name", text: name
    assert_select ".main-bar__logo-mobile a.harmony-logo img.harmony-logo__mark[alt='']", 1
  end
end

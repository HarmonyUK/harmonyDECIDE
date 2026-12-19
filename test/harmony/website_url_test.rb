# frozen_string_literal: true

require "test_helper"

# config/initializers/harmony_website_url.rb (harmony-ops-9644e7, final review M5).
# Sign in, sign-out and /harmony/signed_out read HARMONY_WEBSITE_URL through one
# helper, which drops a trailing slash (else "https://harmonyuk.org/" gives "//login")
# and refuses a blank value.
class HarmonyWebsiteUrlTest < ActiveSupport::TestCase
  def with_env(values)
    saved = values.keys.index_with { |name| ENV.fetch(name, nil) }
    values.each { |name, value| value.nil? ? ENV.delete(name) : ENV[name] = value }
    yield
  ensure
    saved.each { |name, value| value.nil? ? ENV.delete(name) : ENV[name] = value }
  end

  test "gives the address as it is set" do
    with_env("HARMONY_WEBSITE_URL" => "https://harmonyuk.test") do
      assert_equal "https://harmonyuk.test", HarmonyWebsiteUrl.fetch
    end
  end

  test "drops trailing slashes and surrounding spaces" do
    ["https://harmonyuk.test/", "https://harmonyuk.test///", " https://harmonyuk.test/ "].each do |value|
      with_env("HARMONY_WEBSITE_URL" => value) do
        assert_equal "https://harmonyuk.test", HarmonyWebsiteUrl.fetch, value.inspect
      end
    end
  end

  test "refuses an unset, blank or slash-only value" do
    [nil, "", "   ", "/", "//"].each do |value|
      with_env("HARMONY_WEBSITE_URL" => value) do
        error = assert_raises(HarmonyWebsiteUrl::NotSet, value.inspect) { HarmonyWebsiteUrl.fetch }
        assert_match(/HARMONY_WEBSITE_URL/, error.message)
      end
    end
  end

  test "the boot check refuses production without a usable address" do
    saved_env = Rails.env
    Rails.env = "production"
    with_env("HARMONY_WEBSITE_URL" => "/", "SECRET_KEY_BASE_DUMMY" => nil) do
      assert_raises(HarmonyWebsiteUrl::NotSet) { HarmonyWebsiteUrl.check_at_boot! }
    end
    with_env("HARMONY_WEBSITE_URL" => "https://harmonyuk.test/", "SECRET_KEY_BASE_DUMMY" => nil) do
      assert_nil HarmonyWebsiteUrl.check_at_boot!
    end
    # The image build (assets:precompile) has no app environment to read.
    with_env("HARMONY_WEBSITE_URL" => nil, "SECRET_KEY_BASE_DUMMY" => "1") do
      assert_nil HarmonyWebsiteUrl.check_at_boot!
    end
  ensure
    Rails.env = saved_env
  end

  test "the boot check does nothing outside production" do
    with_env("HARMONY_WEBSITE_URL" => nil) do
      assert_nil HarmonyWebsiteUrl.check_at_boot!
    end
  end
end

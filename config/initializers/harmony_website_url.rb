# frozen_string_literal: true

# HARMONY_WEBSITE_URL is the website that signs people in (harmonyuk.org). Sign in
# (keycloak_redirect.rb), sign-out (socfed_keycloak_logout.rb) and /harmony/signed_out
# (harmony_website_signed_out.rb) read it through HarmonyWebsiteUrl.fetch, which drops
# any trailing slash, so "https://harmonyuk.org/" does not give "//login", and refuses
# a blank value (harmony-ops-9644e7, final review M5).
#
# It has no default: production refuses to boot without a usable value.
# SECRET_KEY_BASE_DUMMY is set while the image builds (assets:precompile), which has
# no environment to read, so the check skips then.
module HarmonyWebsiteUrl
  class NotSet < StandardError; end

  NOT_SET = "HARMONY_WEBSITE_URL is not set. It is the website that signs people in, for example https://harmonyuk.org."

  # The website's address, with no trailing slash. Raises NotSet if it is unset or blank.
  def self.fetch
    value = ENV.fetch("HARMONY_WEBSITE_URL", "").strip.sub(%r{/+\z}, "")
    raise NotSet, NOT_SET if value.empty?

    value
  end

  def self.check_at_boot!
    return unless Rails.env.production?
    return if ENV["SECRET_KEY_BASE_DUMMY"].present?

    fetch
    nil
  end
end

HarmonyWebsiteUrl.check_at_boot!

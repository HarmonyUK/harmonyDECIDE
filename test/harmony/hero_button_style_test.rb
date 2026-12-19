# frozen_string_literal: true

require "test_helper"

# The home page hero's button (#hero-cta) leads to the space set by
# harmony:homepage:arrange (plan doc-9ma), so Harmony's stylesheets must not hide it.
class HeroButtonStyleTest < ActiveSupport::TestCase
  STYLESHEETS = Rails.root.join("app/packs/stylesheets")

  test "no Harmony stylesheet hides the home page hero's button" do
    hiding = Dir[STYLESHEETS.join("**/*.scss")].flat_map do |path|
      css = File.read(path).gsub(%r{/\*.*?\*/}m, "").gsub(%r{//[^\n]*}, "")
      css.scan(/([^{};]+)\{([^{}]*)\}/).filter_map do |selector, body|
        next unless selector.include?("hero-cta")
        next unless body.match?(/display\s*:\s*none|visibility\s*:\s*hidden/)

        "#{path.delete_prefix("#{Rails.root}/")}: #{selector.squish}"
      end
    end

    assert_empty hiding, "these rules hide the hero button"
  end
end

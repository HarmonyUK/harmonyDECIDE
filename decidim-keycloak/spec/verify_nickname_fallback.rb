# frozen_string_literal: true

# Verify for bead memberscharter-e3186d: a blank nickname posted from the
# omniauth completion form must fall back to generating from the name,
# never to the bare disambiguator ("_2", "_3", ...).
#
# Run: docker compose exec -T app bundle exec rails runner decidim-keycloak/spec/verify_nickname_fallback.rb
# Read-only: normalized_nickname only computes; nothing is persisted.

org = Decidim::Organization.first!

form = Decidim::OmniauthRegistrationForm.from_params(
  name: "Zz Nickcheck Fixture",
  nickname: "",
  email: "zznickcheck@example.invalid",
  provider: "keycloakopenid",
  uid: "zz-nickcheck"
).with_context(current_organization: org)

got = form.normalized_nickname
expected = "zz_nickcheck_fixture"

failures = 0
if got == expected
  puts "PASS: blank nickname fell back to name (#{got.inspect})"
else
  failures += 1
  puts "FAIL: expected #{expected.inspect}, got #{got.inspect}"
end

# The nil case (provider sent no nickname at all) must keep working too.
nil_form = Decidim::OmniauthRegistrationForm.from_params(
  name: "Zz Nickcheck Fixture",
  email: "zznickcheck@example.invalid",
  provider: "keycloakopenid",
  uid: "zz-nickcheck"
).with_context(current_organization: org)

nil_got = nil_form.normalized_nickname
if nil_got == expected
  puts "PASS: nil nickname fell back to name (#{nil_got.inspect})"
else
  failures += 1
  puts "FAIL (nil case): expected #{expected.inspect}, got #{nil_got.inspect}"
end

puts "EXPECTED_FAILURES_THIS_RUN: #{failures}"

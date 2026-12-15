# frozen_string_literal: true

source "https://rubygems.org"

ruby RUBY_VERSION

gem "decidim", "0.32.3"
gem "decidim-conferences", "0.32.3"
gem "decidim-elections", "0.32.3"
gem "decidim-keycloak", path: "./decidim-keycloak"
# Decidim Awesome is left out until it has a release for Decidim 0.32
# (bead harmony-ops-a232e1).

gem "bootsnap", "~> 1.3"
# Used by kept SocFed code: comment formatting and the inline amendment diff.
gem "commonmarker"
gem "diff-lcs"
gem "mutex_m"
gem "puma", ">= 6.3.1"
gem "sidekiq"

group :development, :test do
  gem "brakeman", "~> 8.0"
  gem "byebug", "~> 11.0", platform: :mri
  gem "decidim-dev", "0.32.3"
  gem "net-imap", "~> 0.5.0"
  gem "net-pop", "~> 0.1.1"
end

group :development do
  gem "letter_opener_web", "~> 2.0"
  gem "listen", "~> 3.1"
  gem "web-console", "~> 4.2"
end

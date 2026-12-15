# frozen_string_literal: true

require "omniauth/strategies/keycloak-openid"

module Decidim
  module Keycloak
    # This is the engine that runs on the public interface of keycloak.
    class Engine < ::Rails::Engine
      isolate_namespace Decidim::Keycloak

      # Decidim 0.31 generates the per-provider Devise route helpers
      # (e.g. user_keycloakopenid_omniauth_authorize_path) from the keys of
      # Decidim.omniauth_providers, via the User model's
      #   devise :omniauthable, omniauth_providers: Decidim::OmniauthProvider.available.keys
      # In 0.29 the provider was discovered through Rails.application.secrets.omniauth
      # (removed in Rails 7.2+), so registering it only in the OmniAuth::Builder
      # middleware (below) was enough. In 0.31 it is NOT: without the key here,
      # Devise never builds the route helper and any tenant that enables keycloak
      # 500s when _omniauth_buttons renders. Per-tenant credentials still come from
      # the organization at request time (see the middleware setup lambda below);
      # this entry only needs to make the provider known to Decidim/Devise.
      config.before_initialize do
        Decidim.omniauth_providers ||= {}
        Decidim.omniauth_providers[:keycloakopenid] ||= {
          enabled: Decidim::Env.new("OMNIAUTH_KEYCLOAK_ENABLED").present?,
          icon: "shield-keyhole-line",
          # bead memberscharter-09dc79 (7 Oct 2026): the /system organization
          # form draws one field per key listed here and saves only what it
          # draws. With just enabled+icon, any save there wiped the tenant's
          # Keycloak credentials (13 Jul incident: every fresh login failed).
          # Listing the keys keeps them on the form; the organization's own
          # settings still override these env defaults.
          client_id: ENV.fetch("OMNIAUTH_KEYCLOAK_CLIENT_ID", nil),
          client_secret: ENV.fetch("OMNIAUTH_KEYCLOAK_CLIENT_SECRET", nil),
          site: ENV.fetch("OMNIAUTH_KEYCLOAK_SITE", nil),
          realm: ENV.fetch("OMNIAUTH_KEYCLOAK_REALM", nil),
          base_url: ENV.fetch("OMNIAUTH_KEYCLOAK_BASE_URL", nil)
        }
      end

      # Decidim::OmniauthHelper#oauth_icon asks for "keycloakopenid-fill": the
      # organization's provider settings carry no icon of their own. Without
      # this, development and test raise and production shows a generic icon.
      initializer "decidim_keycloak.icons" do
        Decidim.icons.register(name: "keycloakopenid-fill", icon: "shield-keyhole-line",
                               category: "system", description: "Keycloak sign-in", engine: :core)
      end

      initializer "decidim.keycloak.middleware" do |app|
        # Decidim 0.31 retired Rails.application.secrets (removed in Rails 7.2+).
        # Gate the middleware on an env flag instead; per-tenant credentials are
        # still read from the organization at request time (see below).
        next unless Decidim::Env.new("OMNIAUTH_KEYCLOAK_ENABLED").present?

        app.config.middleware.use OmniAuth::Builder do
          provider :keycloak_openid, setup: lambda { |env|
            request = Rack::Request.new(env)
            organization = Decidim::Organization.find_by(host: request.host)
            config = organization.enabled_omniauth_providers[:keycloakopenid]
            env["omniauth.strategy"].options[:client_id] = config[:client_id]
            env["omniauth.strategy"].options[:client_secret] = config[:client_secret]
            env["omniauth.strategy"].options[:client_options] = { site: config[:site], realm: config[:realm], base_url: config[:base_url], redirect_uri: request.url.split("?").first + "/callback" } # remove the language parameter from the callback url
          }
        end
      end

      config.to_prepare do
        class OmniAuth::Strategies::KeycloakOpenId
          # bead memberscharter-57f017 (9 Jul 2026): key identities on the
          # STABLE OIDC subject, not the mutable preferred_username. Matches
          # omniauth-keycloak's own default and SocfedAuth's bridge identity.
          uid { raw_info["sub"] }

          info do
            {
              nickname: raw_info["preferred_username"],
              name: raw_info["name"],
              email: raw_info["email"]
            }
          end
        end

        # bead memberscharter-e3186d (26 Aug 2026): the omniauth completion
        # form posts a blank nickname as "" — `nickname || name` treats "" as
        # present, so the name fallback never fires and nicknamize("")
        # degenerates into the bare disambiguator ("_2", "_3", …).
        Decidim::OmniauthRegistrationForm.class_eval do
          def normalized_nickname
            Decidim::UserBaseEntity.nicknamize(nickname.presence || name, current_organization.id)
          end
        end
      end

      initializer "decidim_keycloak.webpacker.assets_path" do
        Decidim.register_assets_path File.expand_path("app/packs", root)
      end
    end
  end
end

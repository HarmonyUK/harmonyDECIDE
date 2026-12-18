# frozen_string_literal: true

# Log out on the Forum also ends the Keycloak session. memberscharter-048abf.
#
# Stock Log out ends only the Decidim session. Keycloak keeps its own (a persistent
# cookie, remembered for up to 15 days by the realm's SSO Session Max Remember Me;
# c79cd9, 72709e), and a signed-out visitor is sent straight back through
# /users/sign_in to Keycloak, so Log out was undone at once. On a shared device the
# next person was signed in as the previous one.
#
# Now Log out ends with a page that POSTs to Keycloak's end_session endpoint (the same
# auto-submitting form as keycloak_redirect.rb). A POST keeps the id token out of
# URLs, so it is not in nginx access logs or browser history. Keycloak then returns
# to the Forum home page (and on to the website's /login, via the theme's bounce):
#
# - With id_token_hint, Keycloak logs out without asking. The id token is kept at
#   sign-in in its own encrypted, HttpOnly, host-only cookie, sent only to
#   /<locale>/users/sign_out. It is not in the session cookie: an id token is over 1 KB, and a
#   session cookie past 4 KB raises CookieOverflow and breaks sign-in.
# - Without a hint (signed in before this shipped, a token too big for a cookie, or a
#   hint that does not decrypt), Keycloak asks "Do you want to log out?". A hint from
#   a different Keycloak session than the browser's (another device, an older
#   sign-in) gets the question too, so a hint cannot sign anyone out of another
#   device. Keycloak 26.4.2 accepts an expired hint. All three tested on a local
#   26.4.2, 12 Oct 2026. Not tested: a hint signed with a key Keycloak has since
#   rotated out may get an error page instead of the question.
#
# Keycloak only returns to URIs listed for the harmony-decidim client in realm
# HarmonyAuth, so list this site's post-logout URI there.
#
# Not covered: account deletion and a blocked user's sign-out call sign_out directly,
# not Devise's destroy (follow-up bead).
#
# Verify: decidim-app/verify_keycloak_logout.rb in socfed-ops.
module SocfedKeycloakLogout
  HINT_COOKIE = "socfed_kc_hint"

  # Decidim 0.32 puts the locale in the sign-out path (/en/users/sign_out), and a
  # browser sends a cookie only to its own path. So there is one hint cookie per
  # locale the organisation offers, scoped to that locale's sign-out path. They need
  # separate names: Rails keeps one cookie per name in a response.
  def self.hint_cookie_name(locale)
    "#{HINT_COOKIE}_#{locale.to_s.tr("-", "_")}"
  end

  # [[name, path], ...] for each of the organisation's locales.
  def self.hint_cookies(organization)
    locales = Array(organization&.available_locales).presence || [I18n.default_locale.to_s]
    routes = Decidim::Core::Engine.routes.url_helpers
    locales.map { |locale| [hint_cookie_name(locale), routes.destroy_user_session_path(locale:)] }
  end

  # The organisation's Keycloak settings, or nil if it does not use Keycloak.
  def self.keycloak_config(organization)
    config = organization&.enabled_omniauth_providers&.dig(:keycloakopenid)
    config if config.present? && config[:site].present? && config[:client_id].present?
  end

  # Built from the same settings the omniauth-keycloak strategy uses for its discovery
  # URL (its setup_phase and auth_url_base), with Keycloak's logout path. nil if the
  # settings do not make a URL.
  def self.logout_endpoint(config)
    realm = config[:realm].presence || config[:client_id]
    base_url = config[:base_url].nil? ? "/auth" : config[:base_url].to_s
    URI.join(config[:site].to_s, "#{base_url}/realms/#{realm}/protocol/openid-connect/logout").to_s
  rescue URI::Error
    nil
  end

  private

  # Devise sends both a sign-out and an "already signed out" request here
  # (devise 4.9.4 sessions_controller.rb:75).
  # Devise 5 passes non_navigational_status (:unauthorized when already signed out).
  def respond_to_on_destroy(non_navigational_status: :no_content)
    config = SocfedKeycloakLogout.keycloak_config(current_organization)
    endpoint = config && SocfedKeycloakLogout.logout_endpoint(config)
    unless endpoint
      Rails.logger.warn("SocfedKeycloakLogout: no Keycloak logout URL for #{current_organization&.host}; " \
                        "Keycloak session left alive")
      return super(non_navigational_status:)
    end

    hint = socfed_keycloak_logout_hint
    SocfedKeycloakLogout.hint_cookies(current_organization).each { |name, path| cookies.delete(name, path:) }

    fields = { client_id: config[:client_id] }
    fields[:id_token_hint] = hint if hint.present?
    # The website's sign-out ends its own session and sends the person back to the Forum.
    next_url = CGI.escape("https://#{current_organization.host}/")
    fields[:post_logout_redirect_uri] = "#{ENV.fetch("HARMONY_WEBSITE_URL")}/api/auth/signed-out?next=#{next_url}"

    respond_to do |format|
      format.all { head non_navigational_status }
      format.any(*navigational_formats) do
        render inline: SOCFED_LOGOUT_FORM, locals: { endpoint: endpoint, fields: fields }, layout: false
      end
    end
  end

  SOCFED_LOGOUT_FORM = <<~ERB
    <!DOCTYPE html>
    <html>
      <head>
        <title>Signing out...</title>
      </head>
      <body onload="document.forms[0].submit();">
        <form method="POST" action="<%= endpoint %>">
          <% fields.each do |name, value| %>
            <input type="hidden" name="<%= name %>" value="<%= value %>">
          <% end %>
          <noscript><button type="submit">Finish signing out</button></noscript>
        </form>
      </body>
    </html>
  ERB

  # nil when the cookie is missing or does not decrypt.
  def socfed_keycloak_logout_hint
    value = cookies.encrypted[SocfedKeycloakLogout.hint_cookie_name(params[:locale].presence || I18n.locale)]
    value.is_a?(String) ? value : nil
  end
end

# Keeps Keycloak's id token at sign-in, for SocfedKeycloakLogout.
module SocfedKeycloakLogoutHint
  # Browsers silently drop a cookie whose name and value pass 4096 bytes. The value
  # sent is the encrypted envelope, base64 and then percent-escaped, so it is checked
  # as sent (socfed_hint_fits?). This early limit only saves
  # encrypting a token that cannot fit.
  MAX_TOKEN_BYTES = 2400
  MAX_COOKIE_BYTES = 4096

  # Also serves the finish-account form's POST, which carries no omniauth.auth: the
  # hint written by the callback before it stays as it is.
  def create
    socfed_keep_keycloak_logout_hint
    super
  end

  private

  def socfed_keep_keycloak_logout_hint
    auth = request.env["omniauth.auth"]
    return unless auth && auth["provider"].to_s == "keycloakopenid"

    # A hint left by an earlier sign-in on this device belongs to that sign-in. Expire
    # it first, so a sign-in that brings no usable token never keeps someone else's.
    # (cookies.delete would do nothing: the browser sends the hint only to
    # /<locale>/users/sign_out, not here.) A new hint below replaces this in the same response.
    hint_cookies = SocfedKeycloakLogout.hint_cookies(current_organization)
    hint_cookies.each { |name, path| cookies[name] = socfed_hint_options(value: "", expires: Time.at(0), path:) }

    id_token = auth.dig("extra", "id_token")
    return unless id_token.is_a?(String) && id_token.present?
    return if id_token.bytesize > MAX_TOKEN_BYTES
    return unless hint_cookies.all? { |name, _path| socfed_hint_fits?(name, id_token) }

    # As long as Keycloak remembers a session (15 days: realm SSO Session Max
    # Remember Me, c79cd9 and 72709e). Each Keycloak sign-in
    # writes a new hint.
    hint_cookies.each do |name, path|
      cookies.encrypted[name] = socfed_hint_options(value: id_token, expires: 15.days, path:)
    end
  rescue ActionDispatch::Cookies::CookieOverflow
    # A missing hint only means Keycloak asks before logging out. It must never
    # break sign-in.
    nil
  end

  def socfed_hint_options(value:, expires:, path:)
    { value: value, path:, httponly: true, secure: true,
      same_site: :lax, expires: expires }
  end

  # Encrypts the token in a scratch cookie jar and measures it as the browser gets it.
  def socfed_hint_fits?(name, id_token)
    scratch = ActionDispatch::Request.new(Rails.application.env_config.merge("rack.url_scheme" => "https"))
                                     .cookie_jar
    scratch.encrypted[name] = id_token
    sent = Rack::Utils.escape(scratch[name].to_s)
    name.bytesize + 1 + sent.bytesize <= MAX_COOKIE_BYTES
  end
end

# Asks Keycloak for an id token at sign-in, for SocfedKeycloakLogoutHint.
#
# Keycloak issues an id token only when the request's scope includes openid. The
# decidim-keycloak engine sets no scope, and neither does omniauth-keycloak 1.5.3, so
# until this change the Forum got none: the hint cookie stayed empty, and from the
# first deploy of this file (13 Oct 2026) Keycloak always asked "Do you want to log
# out?". Sign-in worked without it because the strategy's raw_info decodes the ACCESS
# token. Asking for openid changes the access token only by adding openid to its
# scope claim (checked on a local Keycloak 26.4.2 with a groups mapper, 13 Oct 2026).
# Neither Decidim nor the decidim-keycloak engine reads that claim: the engine takes
# only sub, preferred_username, name and email (checked on the live app, 13 Oct 2026).
#
# Outside request.env, the auth hash goes only into Decidim's omniauth_registration
# event (decidim-core 0.31.5), not the session or a page, so the id token cannot
# overflow the 4 KB session cookie. The same hash has always carried the access
# token, which is larger. Checked 13 Oct 2026.
module SocfedKeycloakOpenidScope
  # Adds openid to a scope already set, including one sent with the request. A scope
  # that is not a string (a visitor's scope[]=...) is dropped, not sent mangled.
  def authorize_params
    params = super
    scope = params[:scope]
    scopes = scope.is_a?(String) || scope.is_a?(Symbol) ? scope.to_s.split : []
    params[:scope] = (["openid"] | scopes).join(" ")
    params
  end
end

Rails.application.config.to_prepare do
  unless Decidim::Devise::SessionsController.ancestors.include?(SocfedKeycloakLogout)
    Decidim::Devise::SessionsController.prepend(SocfedKeycloakLogout)
  end
  unless Decidim::Devise::OmniauthRegistrationsController.ancestors.include?(SocfedKeycloakLogoutHint)
    Decidim::Devise::OmniauthRegistrationsController.prepend(SocfedKeycloakLogoutHint)
  end
end

# Its own block, so a missing strategy class can never stop the Forum booting. The
# decidim-keycloak engine requires it when it loads, so it is there in practice.
Rails.application.config.to_prepare do
  if defined?(OmniAuth::Strategies::KeycloakOpenId)
    strategy = OmniAuth::Strategies::KeycloakOpenId
    strategy.prepend(SocfedKeycloakOpenidScope) unless strategy.ancestors.include?(SocfedKeycloakOpenidScope)
  else
    Rails.logger.warn("SocfedKeycloakOpenidScope: no Keycloak strategy loaded; sign-in gets no id token")
  end
end

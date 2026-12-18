# frozen_string_literal: true

# Sign-in goes to the website (HARMONY_WEBSITE_URL, harmonyuk.org), which signs the
# person in by an emailed link or code and gives the browser a Keycloak session. The
# website sends the browser back here with from_website=1, and this page then submits
# the form to Keycloak (realm HarmonyAuth), which signs the person in without asking.
# Keycloak is the only way to sign in, so the stock sign-in form is never shown.
# Without from_website=1 the person goes to the website; with it, they go to Keycloak.
# That marker is what stops the two sites sending the person back and forth for ever.
#
# HARMONY_WEBSITE_URL has no default: production refuses to boot without it.
#
# Ported from SocFed's app (memberscharter-aa51b3, memberscharter-501338) for
# epic harmony-ops-f3ad0d. The harmonyWEB redirect and the SocFed link card are
# gone: Harmony's Decidim signs in through Keycloak only.
# SECRET_KEY_BASE_DUMMY is set while the image builds (assets:precompile), which has
# no environment to read.
if Rails.env.production? && ENV["SECRET_KEY_BASE_DUMMY"].blank? && ENV["HARMONY_WEBSITE_URL"].blank?
  raise "HARMONY_WEBSITE_URL is not set. It is the website that signs people in, for example https://harmonyuk.org."
end

Rails.application.config.to_prepare do
  Decidim::Devise::SessionsController.class_eval do
    before_action :redirect_to_keycloak, only: [:new]

    private

    # After a failed sign-in, show the message, a Try again button and a contact
    # address instead of the auto-submitting form. With a live Keycloak session, that
    # form would return at once to the callback, so a failure that kept happening
    # would cycle without end and the message would never show.
    # SocfedOmniauthFlash (socfed_omniauth_flash.rb) sets :socfed_sign_in_failed.
    def render_sign_in_failed(message)
      flash.clear
      flash.now[:alert] = message
      render inline: <<~ERB, layout: true, locals: { contact_email: ENV.fetch("HARMONY_CONTACT_EMAIL", "") }
        <% add_decidim_page_title("Sign in") %>
        <%= render(layout: "layouts/decidim/shared/layout_center") do %>
          <div class="flex justify-center">
            <h1 class="title-decorator my-12">Sign in</h1>
          </div>
          <form method="POST" action="<%= decidim.user_keycloakopenid_omniauth_authorize_path %>">
            <input type="hidden" name="authenticity_token" value="<%= form_authenticity_token %>">
            <div class="form__wrapper-block">
              <button type="submit" class="button button__lg button__secondary">Try again</button>
            </div>
          </form>
          <% if contact_email.present? %>
            <p class="text-center my-8">
              If this keeps happening, email <%= mail_to contact_email %>.
            </p>
          <% end %>
        <% end %>
      ERB
    end

    # The website's /login, told to come back to this site's sign-in page with
    # from_website=1. Decidim's stored location stays in the session, so after
    # Keycloak the person lands on the page they started from.
    def redirect_to_website
      back = "https://#{current_organization.host}/users/sign_in?from_website=1"
      redirect_to "#{ENV.fetch("HARMONY_WEBSITE_URL")}/login?redirect_uri=#{CGI.escape(back)}", allow_other_host: true
    end

    def redirect_to_keycloak
      return if user_signed_in?
      return unless current_organization.enabled_omniauth_providers.key?(:keycloakopenid)

      # Reading the flash on every visit also drops what an earlier page left in it,
      # so it does not ride through Keycloak to the page after sign-in.
      failed = flash[:socfed_sign_in_failed]
      return render_sign_in_failed(failed) if failed.present?

      return redirect_to_website unless params[:from_website] == "1"

      # A form that submits itself to the OmniAuth POST endpoint.
      render inline: <<~ERB
        <!DOCTYPE html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="robots" content="noindex">
            <title>Signing in</title>
          </head>
          <body onload="document.forms[0].submit();">
            <form method="POST" action="<%= decidim.user_keycloakopenid_omniauth_authorize_path %>">
              <input type="hidden" name="authenticity_token" value="<%= form_authenticity_token %>">
              <noscript>
                <p>JavaScript is off. <button type="submit">Continue to sign in</button></p>
              </noscript>
            </form>
          </body>
        </html>
      ERB
    end
  end
end

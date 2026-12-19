# frozen_string_literal: true

# Sign-in goes straight to Keycloak (realm HarmonyAuth). Keycloak is the only way
# to sign in, so the stock sign-in form is never shown.
#
# Ported from SocFed's app (memberscharter-aa51b3, memberscharter-501338) for
# epic harmony-ops-f3ad0d. The harmonyWEB redirect and the SocFed link card are
# gone: Harmony's Decidim signs in through Keycloak only.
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

    def redirect_to_keycloak
      return if user_signed_in?
      return unless current_organization.enabled_omniauth_providers.key?(:keycloakopenid)

      # Reading the flash on every visit also drops what an earlier page left in it,
      # so it does not ride through Keycloak to the page after sign-in.
      failed = flash[:socfed_sign_in_failed]
      return render_sign_in_failed(failed) if failed.present?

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

# frozen_string_literal: true

# The facts in Harmony's email frame (design doc-3qn, bead harmony-ops-3e3eee).
# layouts/decidim/mailer.html.erb and layouts/decidim/_mailer_logo.html.erb
# print them. They match the footer of the Harmony Mosaico template that
# CiviMail uses and the website's content/emailFrame.ts: keep all three in step.
module Harmony
  module Mail
    COMPANY = "Harmony Party UK LTD"
    POSTAL_ADDRESS = "42 Jackson Road, Ely, Cardiff, CF5 4PX"
    PRIVACY_URL = "https://harmonyuk.org/privacy"
    PRIVACY_LABEL = "Privacy notice"
    MARK_URL = "https://harmonyuk.org/brand/harmony_mark_128.png"
    MARK_ALT = "Harmony UK"
  end
end

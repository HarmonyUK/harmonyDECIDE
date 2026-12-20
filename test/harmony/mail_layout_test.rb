# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/participatory_processes/test/factories"
require "decidim/proposals/test/factories"

# Harmony's email frame (design doc-3qn, plan doc-687 task 2, bead
# harmony-ops-3e3eee). Every Decidim mail goes through
# layouts/decidim/mailer.html.erb, which copies the Harmony Mosaico template
# that CiviMail uses: Arial, ink on white inside cream, red buttons, the
# Harmony mark, and a footer with the company, the address and the privacy link.
class MailLayoutTest < ActionMailer::TestCase
  include FactoryBot::Syntax::Methods

  SOCFED_LOOK = ["#c23520", "#252428", "#9e2a18", "#f4f2e8", "#fbfaf6", "#6b6862", "#e0dcd2",
                 "Atkinson", "Archivo", "sf-", "sfd-", "socfed"].freeze

  setup do
    @organization = create(:organization, host: "decide.example.org", available_locales: [:en], default_locale: :en)
    @user = create(:user, :confirmed, organization: @organization, locale: "en")
  end

  def reset_password_html
    mail = Decidim::DecidimDeviseMailer.reset_password_instructions(@user, "a-token")
    mail.html_part ? mail.html_part.body.to_s : mail.body.to_s
  end

  def assert_harmony_look(html)
    assert_includes html, 'name="harmony-mail-layout"'
    assert_includes html, "#c71010"
    assert_includes html, "#faf7f1"
    assert_includes html, "Arial"
    SOCFED_LOOK.each { |old| assert_not_includes html, old, "still has SocFed's #{old}" }
  end

  test "uses the Harmony frame" do
    assert_harmony_look(reset_password_html)
  end

  # premailer inlines the stock decidim_email pack when the mail is sent. Its
  # td and link rules must not decide the colour or font of anything, such as
  # the mark's alt text when a mail app blocks images.
  test "keeps Harmony's colours and font after premailer inlines the stock styles" do
    Decidim::DecidimDeviseMailer.reset_password_instructions(@user, "a-token").deliver_now
    mail = ActionMailer::Base.deliveries.last
    doc = Nokogiri::HTML((mail.html_part || mail).body.to_s)
    last = ->(style, prop) { style.to_s.scan(/(?:^|;)\s*#{prop}\s*:\s*([^;]+)/).flatten.last&.strip }
    stock = doc.css("body [style]").select do |e|
      last.call(e["style"], "color").to_s.match?(/#0a0a0a|#5295ad/i) || last.call(e["style"], "font-family").to_s.start_with?("Helvetica")
    end

    assert_empty(stock.map { |e| "#{e.name}: #{e["style"]}" })
  end

  # Classic Outlook ignores max-width: an Outlook-only table holds the card at
  # 570px, as the Mosaico reference does. A table cell grows to fit its longest
  # word, so the content cell breaks long words. Both checked as sent.
  test "holds the card at 570px in Outlook and breaks long words, after premailer" do
    Decidim::DecidimDeviseMailer.reset_password_instructions(@user, "a-token").deliver_now
    html = (ActionMailer::Base.deliveries.last.html_part || ActionMailer::Base.deliveries.last).body.to_s
    content = Nokogiri::HTML(html).at_css("td.harmony-content")

    assert_includes html, '<!--[if mso]><table role="presentation" width="570" align="center"'
    assert_includes html, "<!--[if mso]></td></tr></table><![endif]-->"
    assert_includes content["style"], "overflow-wrap: anywhere"
    assert_includes content["style"], "word-break: break-word"
  end

  test "shows the Harmony mark even when the organisation has a logo" do
    @organization.logo.attach(io: Rails.public_path.join("socfed-mark-hires.png").open, filename: "logo.png")
    @organization.save!
    html = reset_password_html
    images = Nokogiri::HTML(html).css("img")

    assert_equal 1, images.size
    assert_equal Harmony::Mail::MARK_URL, images.first["src"]
    assert_equal "Harmony UK", images.first["alt"]
    assert_not_includes html, "logo.png"
  end

  test "footer holds the company, the address and the privacy link with no slots filled" do
    footer = Nokogiri::HTML(reset_password_html).at_css(".harmony-footer")

    assert footer, "no .harmony-footer"
    assert_includes footer.text, Harmony::Mail::COMPANY
    assert_includes footer.text, Harmony::Mail::POSTAL_ADDRESS
    assert footer.at_css("a[href='#{Harmony::Mail::PRIVACY_URL}']"), "no privacy link"
    assert_empty footer.css("div").select { |d| d.text.strip.empty? && d.css("img").empty? }, "an empty footer row"
  end

  test "the digest keeps its groups in Harmony colours" do
    titles = ["Bike lanes", "Library hours"]
    ids = titles.map do |title|
      process = create(:participatory_process, :published, organization: @organization)
      component = create(:proposal_component, :published, participatory_space: process)
      proposal = create(:proposal, :published, component:, title: { en: title })
      create(:notification, user: @user, resource: proposal,
                            event_name: "decidim.events.proposals.proposal_published",
                            event_class: "Decidim::Proposals::PublishProposalEvent").id
    end
    mail = Decidim::NotificationsDigestMailer.digest_mail(@user, ids)
    html = mail.html_part ? mail.html_part.body.to_s : mail.body.to_s
    groups = Nokogiri::HTML(html).css(".harmony-digest-group")

    assert_equal 2, groups.size
    titles.each { |title| assert_includes html, title }
    assert_harmony_look(html)
  end
end

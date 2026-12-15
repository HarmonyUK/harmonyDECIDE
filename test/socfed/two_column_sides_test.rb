# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/participatory_processes/test/factories"
require "decidim/debates/test/factories"
require "decidim/comments/test/factories"

# Two-sided debates on Decidim 0.32 (config/initializers/socfed_two_column_sides.rb,
# app/cells/decidim/comments/two_columns_comments/show.erb and the comment JS views).
class TwoColumnSidesTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods

  setup do
    @organization = create(:organization, host: "www.example.com")
    process = create(:participatory_process, :published, organization: @organization)
    @component = create(:debates_component, :published, participatory_space: process)
  end

  def debate(**attrs)
    create(:debate, component: @component, comments_layout: "two_columns", **attrs)
  end

  def comment(debate, alignment, votes = 0)
    c = create(:comment, commentable: debate, root_commentable: debate, alignment:)
    c.update_columns(up_votes_count: votes)
    c
  end

  def page_for(debate, lead)
    original = SocfedTwoColumnSides.method(:draw_lead)
    SocfedTwoColumnSides.define_singleton_method(:draw_lead) { lead }
    begin
      get Decidim::ResourceLocatorPresenter.new(debate).path
    ensure
      SocfedTwoColumnSides.define_singleton_method(:draw_lead, original)
    end
    assert_response :success
    Nokogiri::HTML(response.body)
  end

  test "the lead side comes first in the desktop columns and the phone switch" do
    d = debate
    comment(d, 1)
    2.times { comment(d, -1) }
    doc = page_for(d, -1)

    columns = doc.css("#desktopContainer > div").map { |el| el["class"] }
    assert_equal ["comments-section__against", "comments-section__in-favor"], columns
    buttons = doc.css("[data-socfed-side-switch] [data-socfed-show]").map { |b| b["data-socfed-show"] }
    assert_equal %w(both -1 1), buttons
    counts = doc.css("[data-socfed-count]").to_h { |c| [c["data-socfed-count"], c.text] }
    assert_equal({ "-1" => "2", "1" => "1" }, counts)
  end

  test "each phone-list thread carries its side and its own ids" do
    d = debate
    c1 = comment(d, 1)
    c2 = comment(d, -1)
    doc = page_for(d, 1)

    sides = doc.css("#mobileContainer > .comment-thread").to_h { |t| [t.at_css("[id^=comment_]")["id"], t["data-socfed-side"]] }
    assert_equal({ "comment_#{c1.id}" => "1", "comment_#{c2.id}" => "-1" }, sides)
    desktop_ids = doc.css("#desktopContainer [id]").map { |e| e["id"] }.reject { |i| i.match?(/\Acomment_\d+\z/) }
    phone_ids = doc.css("#mobileContainer [id]").map { |e| e["id"] }
    refute_empty desktop_ids
    assert_empty desktop_ids & phone_ids
  end

  test "once the end time has passed, each side's top comment is lifted, lead side first, also on phones" do
    d = debate(start_time: 3.days.ago, end_time: 1.day.ago)
    top_for = comment(d, 1, 5)
    comment(d, 1)
    top_against = comment(d, -1, 4)
    doc = page_for(d, -1)

    lifted = doc.css("#desktopContainer .top-comment [id^=comment_]").map { |e| e["id"] }
    assert_equal ["comment_#{top_against.id}", "comment_#{top_for.id}"], lifted
    phone = doc.css("#mobileContainer > .comment-thread").map { |t| t.at_css("[id^=comment_]")["id"] }
    assert_equal ["comment_#{top_against.id}", "comment_#{top_for.id}"], phone.first(2)
    assert_equal phone.uniq, phone
  end

  test "the first fetch after page load leaves the phone list of a two-sided debate in place" do
    d = debate
    comment(d, 1)
    get Decidim::Comments::Engine.routes.url_helpers.comments_path,
        params: { commentable_gid: d.to_signed_global_id.to_s, order: "older" }, xhr: true, as: :js
    assert_response :success
    refute_includes response.body, "el.remove()"
    assert_includes response.body, "comments:loaded"
  end

  test "comments loaded into the phone list get their side and phone ids" do
    d = debate
    c = comment(d, -1)
    get Decidim::Comments::Engine.routes.url_helpers.comments_path,
        params: { commentable_gid: d.to_signed_global_id.to_s, order: "older", offset: 0, load_more: 1 }, xhr: true, as: :js
    assert_response :success
    assert_includes response.body, %(data-socfed-side=\\"-1\\")
    assert_includes response.body, SocfedTwoColumnSides::PHONE_SUFFIX
    assert_includes response.body, "comment_#{c.id}"
  end
end

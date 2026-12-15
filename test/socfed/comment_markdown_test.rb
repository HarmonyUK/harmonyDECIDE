# frozen_string_literal: true

require "test_helper"
require "capybara"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/participatory_processes/test/factories"
require "decidim/debates/test/factories"
require "decidim/comments/test/factories"

# Comment formatting (config/initializers/socfed_comment_markdown.rb) on the
# commonmarker 2 API: hard line breaks and strikethrough, nothing more.
class CommentMarkdownTest < ActionDispatch::IntegrationTest
  include FactoryBot::Syntax::Methods

  test "a comment's markdown renders line breaks and strikethrough only" do
    organization = create(:organization, host: "www.example.com")
    process = create(:participatory_process, :published, organization:)
    component = create(:debates_component, :published, participatory_space: process)
    debate = create(:debate, component:)
    create(:comment, commentable: debate, root_commentable: debate,
                     body: { "en" => "first line\nsecond ~~gone~~ :smile:\n\n| a | b |\n|---|---|\n| 1 | 2 |" })

    get Decidim::Comments::Engine.routes.url_helpers.comments_path,
        params: { commentable_gid: debate.to_signed_global_id.to_s, order: "older" }, xhr: true, as: :js
    assert_response :success
    body = response.body.gsub("\\/", "/").gsub("\\\"", "\"")

    assert_match(/first line<br/, body)
    assert_includes body, "<del>gone</del>"
    assert_includes body, ":smile:"
    refute_includes body, "<table"
  end
end

# frozen_string_literal: true

require "test_helper"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/participatory_processes/test/factories"
require "decidim/proposals/test/factories"

# config/initializers/socfed_proposal_mention_render.rb on Decidim 0.32, which
# added render(plain: true) for plain-text summaries (debate cards, resource
# presenters). Those must get the proposal's title, never the chip's HTML.
class ProposalMentionRenderTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods

  setup do
    @proposal = create(:proposal, title: { "en" => "Fund the branch library" })
    @gid = @proposal.to_global_id.to_s
  end

  def render(content, **options)
    Decidim::ContentRenderers::MentionResourceRenderer.new(content).render(**options)
  end

  test "plain rendering gives the title as text" do
    assert_equal "See Fund the branch library.", render("See #{@gid}.", plain: true)
  end

  test "the HTML rendering still draws the chip with the deep link" do
    html = render("See #{@gid}?commentId=5#comment_5.")

    assert_includes html, "editor-mention"
    assert_match %r{href="[^"]*/proposals/#{@proposal.id}\?commentId=5#comment_5"}, html
    assert html.end_with?("</a>.")
  end
end

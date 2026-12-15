# frozen_string_literal: true

# Badge fix for decidim-debates' highlighted_debates landing-page block. Stock
# 0.31.5 computes items_count from the LIMITed relation, so the heading badge could
# never read above the card limit. Sibling blocks (decidim-blogs posts_count)
# count the full relation, and so does this: the badge shows the space's total
# open debates.
#
# Ported from SocFed's app, badge fix only (bead memberscharter-95b9b1). SocFed's
# card limit of 9 is not ported: it relied on a Decidim Awesome scoped style.
Rails.application.config.to_prepare do
  Decidim::Debates::ContentBlocks::HighlightedDebatesCell.class_eval do
    private

    def items_count
      @items_count ||= debates.size
    end
  end
end

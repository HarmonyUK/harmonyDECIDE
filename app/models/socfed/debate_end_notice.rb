# frozen_string_literal: true

module Socfed
  # The record that a two-sided debate's followers were sent the "debate has ended"
  # notice. Bead memberscharter-68b1ef, plan doc-h7j. Written only by
  # socfed_debate_end_notices.rb.
  class DebateEndNotice < ApplicationRecord
    self.table_name = "decidim_socfed_debate_end_notices"

    # with_deleted: Debate is SoftDeletable (paranoia), and a trashed debate's row stays.
    belongs_to :debate,
               -> { with_deleted },
               class_name: "Decidim::Debates::Debate",
               foreign_key: :decidim_debates_debate_id,
               inverse_of: false
  end
end

# frozen_string_literal: true

# "Debate has ended" notices: one row per two-sided debate whose followers were sent
# the notice. Bead memberscharter-68b1ef (slice 3 of memberscharter-d16883), plan
# doc-h7j. Written by socfed_debate_end_notices.rb (sync-runner job
# debate-end-notices).
#
# The unique index is what makes the notice go once: the script inserts the row and
# publishes the event in one transaction, so a second run, or a second run at the same
# time, finds the row or fails on the index and sends nothing.
#
# end_time is the end the notice was for. The row holds no personal data.
#
# Deleting a debate for good (hard delete) removes its row (on_delete: cascade).
# Trashing it leaves the row.
#
# No updated_at: a row is never edited.
class CreateDecidimSocfedDebateEndNotices < ActiveRecord::Migration[7.2]
  def change
    create_table :decidim_socfed_debate_end_notices do |t|
      t.references :decidim_debates_debate, null: false,
                   foreign_key: { to_table: :decidim_debates_debates, on_delete: :cascade },
                   index: { unique: true, name: "idx_socfed_debate_end_notices_uniq_debate" }
      t.datetime :end_time, null: false
      t.datetime :created_at, null: false
    end
  end
end

# frozen_string_literal: true

# The text an amendment was drafted against — bead memberscharter-43bb4f, doc-dyd.
#
# Stock Decidim stores an emendation as a FULL copy of the proposal's title and body, and
# Amendable::Accept writes that copy straight over the proposal. It never records which
# version of the proposal the copy was taken from, so a stale accept silently reverts
# every change made since (proposal 88, 6 Sep 2026). This SocFed-owned side table holds
# that base text so the guard can tell. The gem's own tables are not migrated: the same
# upgrade-divergence reasoning as decidim_socfed_ranked_votes.
#
# The base is the proposal text the amender SAW when the new-amendment page loaded (a
# signed marker on that page names the proposal's latest PaperTrail version), not the text
# at the moment the draft is saved. When that cannot be established (no marker, a forged
# one, one minted for another proposal) the row is written with source "unknown" and NULL
# title, body and digest, which the guard treats as stale: fail closed.
#
# ON DELETE CASCADE, not `dependent: :destroy`: stock Amendable::DestroyDraft removes
# the amendment with `amendment.delete`, which skips Rails callbacks entirely.
class CreateDecidimSocfedAmendmentBases < ActiveRecord::Migration[7.2]
  def change
    create_table :decidim_socfed_amendment_bases do |t|
      t.references :decidim_amendment, null: false,
                   foreign_key: { to_table: :decidim_amendments, on_delete: :cascade },
                   index: { unique: true, name: "idx_socfed_amendment_bases_on_amendment" }
      # NULL, together with digest, only when source is "unknown".
      t.jsonb :title
      t.jsonb :body
      # SHA-256 of the normalised title + body — Socfed::AmendmentStaleness.digest.
      t.string :digest
      # "recorded" (at draft), "rebased_at_publish" (amender confirmed a stale draft) or
      # "unknown" (the page-load marker could not be verified).
      t.string :source, null: false
      t.timestamps
    end
  end
end

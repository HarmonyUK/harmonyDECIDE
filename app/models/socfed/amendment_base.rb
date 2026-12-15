# frozen_string_literal: true

module Socfed
  # The proposal text one amendment was drafted against — bead memberscharter-43bb4f, doc-dyd.
  #
  # Amendments older than this table have no row. Socfed::AmendmentStaleness derives
  # their base from PaperTrail instead, and never writes it back.
  class AmendmentBase < ApplicationRecord
    self.table_name = "decidim_socfed_amendment_bases"

    UNKNOWN = "unknown"
    SOURCES = ["recorded", "rebased_at_publish", UNKNOWN].freeze

    belongs_to :amendment, class_name: "Decidim::Amendment", foreign_key: :decidim_amendment_id, inverse_of: false

    validates :source, inclusion: { in: SOURCES }
    validates :digest, presence: true, unless: :unknown?
    validates :digest, absence: true, if: :unknown?

    def unknown? = source == UNKNOWN

    # Record (or move) the base to the given title and body.
    def self.record_text!(amendment, title:, body:, source:)
      upsert_row!(amendment, title: title, body: body, source: source,
                             digest: Socfed::AmendmentStaleness.digest(title, body))
    end

    # Record (or move) the base to the proposal's text as it stands IN THE DATABASE.
    #
    # ⚠ Never pass the command's own `amendable`: Decidim::Amendable::Form#i18n_amendable
    # overwrites that object's title/body with plain strings during validation, so
    # recording from it would store the wrong shape and make every amendment look stale.
    def self.record!(amendment, source:, amendable: nil)
      amendable ||= Socfed::AmendmentStaleness.fresh_amendable(amendment)
      raise ActiveRecord::RecordNotFound, "amendable for amendment #{amendment.id} is missing" if amendable.nil?

      record_text!(amendment, title: amendable.title, body: amendable.body, source: source)
    end

    # The base could not be established. Stored as an explicit row so the guard fails closed
    # instead of falling back to a PaperTrail base taken at save time.
    def self.record_unknown!(amendment)
      upsert_row!(amendment, title: nil, body: nil, digest: nil, source: UNKNOWN)
    end

    def self.upsert_row!(amendment, attributes)
      row = find_or_initialize_by(decidim_amendment_id: amendment.id)
      row.update!(attributes)
      row
    end
    private_class_method :upsert_row!
  end
end

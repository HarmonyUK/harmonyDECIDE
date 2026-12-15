# frozen_string_literal: true

require "digest"

module Socfed
  # Has the proposal changed since this amendment was drafted? Bead memberscharter-43bb4f, doc-dyd.
  #
  # Content, never timestamps: proposal updated_at moves with no text change (P19 and P37,
  # 28 Aug 2026), so an updated_at test would block legitimate accepts.
  module AmendmentStaleness
    Result = Struct.new(:base_title, :base_body, :base_digest, :current_title, :current_body,
                        :current_digest, :source, keyword_init: true) do
      # False when neither a recorded row nor PaperTrail could say what the base was.
      def known? = base_digest.present?

      # Unknown counts as stale: fail closed, the reviewer is asked to confirm.
      def stale? = !known? || base_digest != current_digest
    end

    module_function

    def evaluate(amendment, amendable: nil)
      amendable ||= fresh_amendable(amendment)
      return Result.new(source: "unknown") if amendable.nil?

      current = { current_title: amendable.title, current_body: amendable.body,
                  current_digest: digest(amendable.title, amendable.body) }

      # A row with source "unknown" carries a NULL digest, so it evaluates as not known => stale.
      row = Socfed::AmendmentBase.find_by(decidim_amendment_id: amendment.id)
      if row
        return Result.new(base_title: row.title, base_body: row.body, base_digest: row.digest,
                          source: row.source, **current)
      end

      title, body = papertrail_base(amendment, amendable)
      return Result.new(source: "unknown", **current) if title.nil? || body.nil?

      Result.new(base_title: title, base_body: body, base_digest: digest(title, body), source: "papertrail", **current)
    end

    # The proposal read straight from the database, optionally locked.
    # See the ⚠ in Socfed::AmendmentBase.record! for why the in-memory object is unusable.
    # FOR NO KEY UPDATE serialises concurrent accepts and publishes on one proposal without
    # blocking inserts that merely reference it (votes, coauthorships); it is the lock the
    # stock UPDATE of the proposal takes anyway.
    def fresh_amendable(amendment, lock: false)
      klass = amendment.decidim_amendable_type.to_s.safe_constantize
      return nil if klass.nil?

      (lock ? klass.lock("FOR NO KEY UPDATE") : klass).find_by(id: amendment.decidim_amendable_id)
    end

    # For amendments drafted before decidim_socfed_amendment_bases existed: the proposal as
    # it was just before its first PaperTrail version after the draft was created. Every
    # edit to a PUBLISHED proposal is versioned (participant and admin UpdateProposal both
    # go through traceability.update!); UpdateParticipatoryText is not, but only runs
    # before publication. No later version means the text has not changed.
    def papertrail_base(amendment, amendable)
      text_before(amendable.versions.where("created_at > ?", amendment.created_at).reorder(:created_at, :id).first, amendable)
    rescue StandardError => e
      Rails.logger.error("[socfed_amendment_stale_guard] PaperTrail base lookup failed for amendment #{amendment.id}: #{e.class}")
      [nil, nil]
    end

    # The proposal as the new-amendment page showed it: just before the first PaperTrail version
    # with an id above the one the page's signed marker named. Ids, not timestamps: they are
    # monotonic and immune to clock ties. `reorder`, because PaperTrail's versions association
    # carries a default timestamp ordering that `order` would only append to. A savepoint, because
    # this runs inside CreateDraft's transaction: a database error here must not abort it, or the
    # fail-closed record_unknown! that follows could not run.
    def base_after_version(amendable, version_id)
      ActiveRecord::Base.transaction(requires_new: true) do
        text_before(amendable.versions.where("id > ?", version_id).reorder(:id).first, amendable)
      end
    rescue StandardError => e
      Rails.logger.error("[socfed_amendment_stale_guard] PaperTrail base lookup failed for proposal #{amendable.id}: #{e.class}")
      [nil, nil]
    end

    # [title, body] as they were just before `later`; a nil `later` means nothing changed since.
    def text_before(later, amendable)
      return [amendable.title, amendable.body] if later.nil?

      prior = later.reify
      return [nil, nil] if prior.nil?

      [prior.title, prior.body]
    end

    # Normalised the way Decidim's own identical-text check is (Amendable::Form#normalized_body),
    # so equivalent newline escapes never read as a change. Ignored: machine_translations (not
    # text anyone amended) and blank locale values (admin UpdateProposal writes every available
    # locale, participant edits and Accept write only the current one; this organisation has 14).
    def digest(title, body)
      Digest::SHA256.hexdigest(JSON.generate([normalise(title), normalise(body)]))
    end

    def normalise(value)
      hash = value.is_a?(Hash) ? value.to_h.stringify_keys : { "_" => value }
      hash.except("machine_translations").reject { |_locale, text| text.blank? }.sort.to_h.transform_values do |text|
        Decidim::ContentParsers::NewlineParser.new(text.to_s, context: {}).rewrite
      end
    end
  end
end

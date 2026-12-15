# frozen_string_literal: true

# Amendment stale-base guard — bead memberscharter-43bb4f, design doc-dyd (the project lead, 15 Sep 2026).
# Also closes two stock IDORs — bead memberscharter-1013a7 (accept) and memberscharter-94b9c1
# (new/create).
#
# Stock decidim-core 0.31.5: CreateDraft copies the proposal's WHOLE title+body into the
# emendation, and Accept#update_amendable! writes that whole copy back over the proposal.
# Nothing checks the proposal has not changed in between, so accepting an amendment
# drafted against an older text silently reverts every change since — proven on
# proposal 88 (amendment 30 undid amendment 31, 6 Sep 2026).
#
# This does not block. It makes the loss visible and deliberate:
#   * The base is the text the amender SAW. The new-amendment page (app-tree override)
#     carries a signed, expiring marker naming the proposal's latest PaperTrail version;
#     CreateDraft records the proposal as it was at that version (Socfed::AmendmentBase).
#     A missing, forged, expired or foreign marker records an UNKNOWN base: stale.
#   * ReviewForm is invalid for a stale amendment unless socfed_confirmed_digest equals
#     the digest of the CURRENT text — the value the review page's checkbox carries.
#   * Accept re-checks under a row lock INSIDE its transaction, so an edit landing
#     between validation and write still blocks.
#   * The amender gets the same on publish (controller pre-check + PublishDraft lock-time
#     re-check, which sends the amender back to the preview). A confirmed publish RE-BASES
#     the row to the publish-time text (the project lead's call), which matches the first version
#     PublishDraft itself records, so from then on the stock diff shows reverts honestly.
#   * IDOR (1013a7): Decidim::AttributeObject::Form.from_params merges the nested
#     amendment[...] hash OVER the route params, so a submitted amendment[id] would replace
#     the URL's :id. Permission is checked on the URL's amendment while ReviewForm/Accept act
#     on the form's. review and accept refuse any mismatch with Decidim::ActionForbidden.
#   * IDOR (94b9c1): the same from_params merge lets a submitted amendment[amendable_gid]
#     replace a top-level amendable_gid on new/create. The controller's private #amendable_gid
#     (used for the permission check) prefers the top-level value; CreateForm#amendable_gid
#     ends up with the nested one, so CreateDraft acts on whichever proposal the nested value
#     names — not the one the permission check ran against. new and create refuse any mismatch
#     with Decidim::ActionForbidden. update_draft is left alone: UpdateDraft's own amender
#     check already re-derives the amendment from the (equally swappable) form id, so a
#     smuggled amendment[id] there just names someone else's draft and fails that check —
#     reasoned through for 94b9c1; not worth a redundant guard with no way to prove it changes
#     anything.
#
# ⚠ Every staleness read goes to the database (AmendmentStaleness.fresh_amendable):
# Amendable::Form#i18n_amendable mutates the commands' in-memory amendable during validation.
# ⚠ ReviewFormExtension's validation must stay registered AFTER stock
# amendable_form_must_be_valid (it is, because it is added when this module is prepended):
# that validator replaces @errors, so an error added before it would be thrown away.
#
# Prepended modules, never a gem fork. Re-verify on every Decidim upgrade:
# verify_amendment_stale_guard.rb, PHASE=live. Re-verified on 0.32.3 (50 of 50 checks).
# 0.32 closes both IDORs upstream too (AmendmentsController#create_params and
# #review_params); the refusals here are kept as a second check.
module Socfed
  module AmendmentStaleGuard
    EXPECTED_DECIDIM_CORE_VERSION = "0.32.3"
    PUBLISH_CONFIRMATION_KEY = :socfed_amendment_publish_confirmation
    BASE_TOKEN_PURPOSE = :socfed_amendment_base
    BASE_TOKEN_TTL = 30.days

    class StaleBase < StandardError; end

    module CreateFormExtension
      def self.prepended(base)
        base.attribute :socfed_base_token, String
      end
    end

    module CreateDraftExtension
      private

      # The base is the proposal as the amender SAW it when the new-amendment page loaded — not
      # the proposal at the moment of saving, which may already include changes their copied
      # text does not.
      def create_amendment!
        super
        marker = Socfed::AmendmentStaleGuard.verified_base_marker(form.socfed_base_token, amendable)
        fresh = Socfed::AmendmentStaleness.fresh_amendable(@amendment)
        title, body = marker && fresh ? Socfed::AmendmentStaleness.base_after_version(fresh, marker[:version_id]) : [nil, nil]

        # The digest check closes the render window: stock `new` loads the proposal at the start of
        # the request but the marker's version id is read during render, so an update committing in
        # between would name a version whose text the page never showed.
        if title.nil? || body.nil? || Socfed::AmendmentStaleness.digest(title, body) != marker[:digest]
          Socfed::AmendmentBase.record_unknown!(@amendment)
        else
          Socfed::AmendmentBase.record_text!(@amendment, title: title, body: body, source: "recorded")
        end
      end
    end

    module ReviewFormExtension
      def self.prepended(base)
        base.attribute :socfed_confirmed_digest, String
        base.validate :socfed_base_must_be_current_or_confirmed
      end

      private

      def socfed_base_must_be_current_or_confirmed
        return if amendment.nil?

        staleness = Socfed::AmendmentStaleness.evaluate(amendment)
        return unless staleness.stale?
        return if Socfed::AmendmentStaleGuard.confirmed?(socfed_confirmed_digest, staleness)

        errors.add(:base, I18n.t("socfed.amendments.stale_base.accept.error"))
      end
    end

    module AcceptExtension
      def call
        super
      rescue Socfed::AmendmentStaleGuard::StaleBase
        form.errors.add(:base, I18n.t("socfed.amendments.stale_base.accept.error"))
        broadcast(:invalid)
      end

      private

      # First step inside Accept's transaction.
      def accept_amendment!
        locked = Socfed::AmendmentStaleness.fresh_amendable(@amendment, lock: true)
        staleness = Socfed::AmendmentStaleness.evaluate(@amendment, amendable: locked)
        if staleness.stale? && !Socfed::AmendmentStaleGuard.confirmed?(form.socfed_confirmed_digest, staleness)
          raise Socfed::AmendmentStaleGuard::StaleBase
        end

        super
      end
    end

    module PublishDraftExtension
      def call
        super
      rescue Socfed::AmendmentStaleGuard::StaleBase
        # Not :invalid: stock publish_draft renders :edit_draft for that, which shows neither the
        # reason nor the changes. No stock handler listens for this event; the controller
        # extension sees nothing was rendered and sends the amender back to the preview.
        broadcast(:socfed_stale_base)
      end

      private

      # First step inside PublishDraft's transaction.
      def set_first_emendation_version
        locked = Socfed::AmendmentStaleness.fresh_amendable(amendment, lock: true)
        staleness = Socfed::AmendmentStaleness.evaluate(amendment, amendable: locked)
        if staleness.stale?
          confirmation = Socfed::AmendmentStaleGuard.publish_confirmation
          raise Socfed::AmendmentStaleGuard::StaleBase unless Socfed::AmendmentStaleGuard.confirmed?(confirmation, staleness)

          Socfed::AmendmentBase.record!(amendment, source: "rebased_at_publish", amendable: locked)
        end

        super
      end
    end

    # PublishForm is built with from_model, so it never sees request params; the
    # confirmation reaches PublishDraft through a request-scoped thread local instead.
    module AmendmentsControllerExtension
      def new
        socfed_refuse_mismatched_amendable_gid!
        super
      end

      def create
        socfed_refuse_mismatched_amendable_gid!
        super
      end

      def review
        socfed_refuse_mismatched_amendment_id!
        super
      end

      def accept
        socfed_refuse_mismatched_amendment_id!
        super
      end

      def publish_draft
        staleness = Socfed::AmendmentStaleness.evaluate(amendment)
        if staleness.stale? && !Socfed::AmendmentStaleGuard.confirmed?(params[:socfed_confirmed_digest], staleness)
          return socfed_back_to_preview
        end

        Socfed::AmendmentStaleGuard.with_publish_confirmation(params[:socfed_confirmed_digest]) { super() }
        socfed_back_to_preview unless performed?
      end

      private

      # memberscharter-1013a7. Stock from_params ignores a non-hash amendment param, so only a
      # nested hash can smuggle an id.
      def socfed_refuse_mismatched_amendment_id!
        nested = params[:amendment]
        return unless nested.is_a?(ActionController::Parameters) && nested.key?(:id)
        return if nested[:id].to_s == params[:id].to_s

        raise Decidim::ActionForbidden
      end

      # memberscharter-94b9c1. Stock #amendable_gid (private, `params[:amendable_gid] ||
      # params.dig(:amendment, :amendable_gid)`) prefers the top-level value, which is what
      # enforce_permission_to checks; from_params' merge prefers the nested one, which is what
      # CreateForm ends up with. A blank top-level value means both already agree (the
      # controller falls back to the nested value too), so only a genuine mismatch is refused.
      def socfed_refuse_mismatched_amendable_gid!
        nested = params[:amendment]
        return unless nested.is_a?(ActionController::Parameters) && nested[:amendable_gid].present?

        top_level = params[:amendable_gid]
        return if top_level.blank? || top_level.to_s == nested[:amendable_gid].to_s

        raise Decidim::ActionForbidden
      end

      def socfed_back_to_preview
        flash[:alert] = I18n.t("socfed.amendments.stale_base.publish.error")
        redirect_to(preview_draft_amend_path(amendment))
      end
    end

    module_function

    def confirmed?(submitted, staleness)
      expected = staleness.current_digest
      return false if expected.blank? || submitted.blank?

      ActiveSupport::SecurityUtils.secure_compare(submitted.to_s, expected)
    end

    def with_publish_confirmation(value)
      previous = Thread.current[PUBLISH_CONFIRMATION_KEY]
      Thread.current[PUBLISH_CONFIRMATION_KEY] = value.presence
      yield
    ensure
      Thread.current[PUBLISH_CONFIRMATION_KEY] = previous
    end

    def publish_confirmation
      Thread.current[PUBLISH_CONFIRMATION_KEY]
    end

    # The marker the new-amendment page carries: the proposal, its latest PaperTrail version id
    # when the page was rendered, and the digest of the text the page actually showed. Signed
    # (not secret) so a marker cannot be forged for a version the page never rendered. It does
    # not stop an amender reloading the page, which shows them the change, and then submitting
    # older text anyway: that is a deliberate revert, and the stock diff shows it.
    def base_token_for(amendable)
      Rails.application.message_verifier(BASE_TOKEN_PURPOSE).generate(
        { "gid" => amendable.to_gid.to_s, "version_id" => amendable.versions.maximum(:id).to_i,
          "digest" => Socfed::AmendmentStaleness.digest(amendable.title, amendable.body) },
        expires_in: BASE_TOKEN_TTL
      )
    end

    # What the new-amendment page was rendered from ({ version_id:, digest: }), or nil when the
    # marker is missing, forged, expired, malformed, or was minted for a different proposal.
    def verified_base_marker(token, amendable)
      return nil unless token.is_a?(String) && token.present? && amendable

      data = Rails.application.message_verifier(BASE_TOKEN_PURPOSE).verified(token)
      return nil unless data.is_a?(Hash) && data["gid"] == amendable.to_gid.to_s && data["digest"].is_a?(String)

      { version_id: Integer(data["version_id"]), digest: data["digest"] }
    rescue ArgumentError, TypeError
      nil
    end

    def install!
      running = Gem.loaded_specs["decidim-core"]&.version.to_s
      if running != EXPECTED_DECIDIM_CORE_VERSION
        Rails.logger.error("[socfed_amendment_stale_guard] written against decidim-core #{EXPECTED_DECIDIM_CORE_VERSION}, " \
                           "running #{running} — re-run verify_amendment_stale_guard.rb before trusting it")
      end

      prepend_once(Decidim::Amendable::CreateForm, CreateFormExtension)
      prepend_once(Decidim::Amendable::CreateDraft, CreateDraftExtension)
      prepend_once(Decidim::Amendable::ReviewForm, ReviewFormExtension)
      prepend_once(Decidim::Amendable::Accept, AcceptExtension)
      prepend_once(Decidim::Amendable::PublishDraft, PublishDraftExtension)
      prepend_once(Decidim::AmendmentsController, AmendmentsControllerExtension)
    end

    # The `prepended` hooks would re-add form attributes and the validation, so never prepend twice.
    def prepend_once(klass, mod)
      klass.prepend(mod) unless klass.ancestors.include?(mod)
    end
  end
end

Rails.application.config.to_prepare do
  Socfed::AmendmentStaleGuard.install!
end

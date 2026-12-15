# frozen_string_literal: true
#
# Make "Delete my account" remove the person's authorizations as well.
#
# Stock `Decidim::DestroyAccount` blanks the user row but leaves the person's rows in
# `decidim_authorizations`. A verification handler can store the email or other
# identifying data there (in `metadata`, or hashed in `unique_id`), against the
# surviving user id. Scrubbing the metadata alone can leave a reversible hash, so the
# whole row goes. Authorization is Decidim::Traceable, so its PaperTrail versions carry
# the same data and go too.
#
# Ported from SocFed's app (bead memberscharter-992ea8). SocFed's erasure queue and
# its membership, video, and CiviCRM scrubs are not ported: Harmony's Decidim has none
# of those tables.
#
# Where it hooks: `delegate_destroy_to_participatory_spaces` is the last step inside
# DestroyAccount's `Decidim::User.transaction`, so the scrub commits or rolls back with
# the rest of the deletion. A failure here leaves the account intact, never
# half-deleted.
#
# PaperTrail is off for the destroys: destroying a Traceable record writes a `destroy`
# version holding the full row, which would re-create the copy this file removes.
# Existing versions are then deleted by item id.
module SocfedDestroyAccountScrub
  def self.install!
    return if Decidim::DestroyAccount.ancestors.include?(self)

    Decidim::DestroyAccount.prepend(self)
  end

  private

  def delegate_destroy_to_participatory_spaces
    super
    socfed_scrub_leftovers!
  end

  def socfed_scrub_leftovers!
    user_id = current_user.id

    PaperTrail.request(enabled: false) do
      authorization_ids = Decidim::Authorization.where(decidim_user_id: user_id).pluck(:id)
      Decidim::Authorization.where(id: authorization_ids).find_each(&:destroy!)
      PaperTrail::Version.where(item_type: "Decidim::Authorization", item_id: authorization_ids).delete_all
    end
  end
end

Rails.application.config.to_prepare do
  SocfedDestroyAccountScrub.install!
end

# frozen_string_literal: true

# Keep organisation admins out of Decidim's inactive participant deletion
# (harmony-ops-df3418).
#
# The daily task decidim:participants:delete_inactive_participants warns an account
# after 335 days without a sign-in, warns it again 7 days before deletion, and then
# deletes it at 365 days. Stock Decidim 0.32.3 picks the accounts in
# Decidim::InactiveUsersQuery and does not look at the admin flag, so it would warn
# and delete organisation admins too. If every admin were deleted, nobody could run
# the organisation. Each of the query's three steps now leaves out admins
# (decidim_users.admin = true). Admins of a single space are not exempt.
#
# Test: test/harmony/inactive_admins_exempt_test.rb.
module HarmonyInactiveAdminsExempt
  def self.install!
    return if Decidim::InactiveUsersQuery.ancestors.include?(self)

    Decidim::InactiveUsersQuery.prepend(self)
  end

  def for_first_warning(cutoff_date)
    super.where(admin: false)
  end

  def for_last_warning(cutoff_date)
    super.where(admin: false)
  end

  def for_removal(cutoff_date)
    super.where(admin: false)
  end
end

Rails.application.config.to_prepare do
  HarmonyInactiveAdminsExempt.install!
end

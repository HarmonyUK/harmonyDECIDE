# frozen_string_literal: true

require "test_helper"
require "factory_bot"
require "decidim/dev"
require "decidim/core/test/factories"
require "decidim/verifications/test/factories"

# config/initializers/socfed_destroy_account_scrub.rb on Decidim 0.32.
# Stock 0.32.3 DestroyAccount still leaves decidim_authorizations rows behind.
class DestroyAccountScrubTest < ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods

  test "deleting an account removes the person's authorizations and their versions" do
    user = create(:user, :confirmed)
    authorization = create(:authorization, :granted, user:, name: "dummy_authorization_handler",
                                                     metadata: { "email" => "person@example.org" })
    PaperTrail::Version.create!(item_type: "Decidim::Authorization", item_id: authorization.id, event: "update")
    form = Decidim::DeleteAccountForm.from_params(delete_reason: "test").with_context(current_user: user)

    result = nil
    Decidim::DestroyAccount.call(form) do
      on(:ok) { result = :ok }
      on(:invalid) { result = :invalid }
    end

    assert_equal :ok, result
    assert user.reload.deleted?
    assert_not Decidim::Authorization.exists?(authorization.id)
    assert_not PaperTrail::Version.exists?(item_type: "Decidim::Authorization", item_id: authorization.id)
  end
end

ENV["RAILS_ENV"] ||= "test"
# The website that signs people in. Sign in and sign-out read it, so every test
# run needs one, however it is started (bin/ci, bin/rails test).
ENV["HARMONY_WEBSITE_URL"] ||= "https://harmonyuk.test"
require_relative "../config/environment"
require "rails/test_help"

class ActiveSupport::TestCase
  # Run tests in parallel with specified workers
  parallelize(workers: :number_of_processors)

  # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
  fixtures :all

  # Decidim's factories draw unique Faker values from one pool for the whole run,
  # and a long run used up the names (Faker::UniqueGenerator::RetryLimitExceeded).
  # Each test starts with an empty database, so the pool can start empty too.
  teardown { Faker::UniqueGenerator.clear }

  # Add more helper methods to be used by all tests here...
end

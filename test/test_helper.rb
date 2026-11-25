ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with forked processes where available (Linux/macOS CI).
    # Thread-based parallelism is not used: with SQLite, integration tests share
    # one locked connection across threads and their transactions collide.
    # Windows has no fork, so tests run serially there.
    parallelize(workers: :number_of_processors) if Process.respond_to?(:fork)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end

module ApiTestHelpers
  def auth_headers(user_or_token)
    token = user_or_token.is_a?(User) ? ApiToken.issue!(user_or_token).token : user_or_token
    { "Authorization" => "Bearer #{token}" }
  end

  def json
    response.parsed_body
  end

  def assert_unauthorized
    assert_response :unauthorized
    assert_match(/Bearer/, response.headers["WWW-Authenticate"])
    assert json.dig("errors", "base").present?
  end
end

ActionDispatch::IntegrationTest.include(ApiTestHelpers)

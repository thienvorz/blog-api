ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with forked processes where available (Linux/macOS CI);
    # each worker gets its own PostgreSQL database (blog_test-0, blog_test-1, ...).
    # Windows has no fork, so tests run serially there.
    parallelize(workers: :number_of_processors) if Process.respond_to?(:fork)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end

# Uploaded files land in tmp/storage (the :test Disk service); start each run clean.
Minitest.after_run do
  root = ActiveStorage::Blob.services.fetch(:test).root
  FileUtils.rm_rf(Dir.children(root).excluding(".keep").map { |entry| File.join(root, entry) }) if Dir.exist?(root)
end

module ApiTestHelpers
  # The frontend's origin in development and test (config.x.auth.allowed_origins).
  APP_ORIGIN = "http://localhost:5173"
  REFRESH_COOKIE = "refresh_token"

  # Bearer header with a real access token: for a User, one in a new session.
  def auth_headers(user_or_token)
    token = user_or_token.is_a?(User) ? access_token_for(user_or_token) : user_or_token
    { "Authorization" => "Bearer #{token}" }
  end

  # A real access token for +user+, by default in a new session (refresh-token family).
  def access_token_for(user, session: RefreshToken.issue!(user))
    AccessToken.encode(user, session_id: session.family_id)
  end

  # Login, signup, refresh and logout require an allowed Origin header.
  def origin_headers(origin = APP_ORIGIN)
    { "Origin" => origin }
  end

  # The refresh token in the test's cookie jar (nil when absent or cleared).
  def refresh_cookie
    cookies[REFRESH_COOKIE].presence
  end

  # Replaces the jar's refresh cookie, e.g. to replay an old token. Same path
  # as the real one, so clearing it from the server removes it here too.
  def use_refresh_cookie(value)
    cookies.delete(REFRESH_COOKIE)
    cookies.merge("#{REFRESH_COOKIE}=#{value}; path=/api/v1/auth")
  end

  # The Set-Cookie line for the refresh token in the last response, or nil.
  def refresh_set_cookie
    Array(response.headers["Set-Cookie"]).flat_map { |header| header.split("\n") }
      .find { |line| line.start_with?("#{REFRESH_COOKIE}=") }
  end

  # Lowercased attributes of that line, e.g. [ "path=/api/v1/auth", "httponly" ].
  def refresh_set_cookie_attributes
    refresh_set_cookie.to_s.split(";").drop(1).map { |attribute| attribute.strip.downcase }
  end

  def json
    response.parsed_body
  end

  # A multipart upload of test/fixtures/files/<name>. +content_type+ is what the
  # client *claims*; the app must not trust it. Binary mode matters on Windows:
  # text mode would mangle the PNG signature (\r\n, and \x1A reads as EOF).
  def upload(name, content_type = Marcel::MimeType.for(name: name))
    fixture_file_upload(name, content_type, true)
  end

  # A file just over the 5 MB limit that starts with a valid PNG signature, so
  # only the size check can reject it.
  def oversized_png_upload
    file = Tempfile.new([ "large", ".png" ], binmode: true)
    file.write("\x89PNG\r\n\x1A\n".b)
    file.write("\0" * (ImageAttachment::MAX_BYTE_SIZE - 8 + 1))
    file.rewind
    Rack::Test::UploadedFile.new(file.path, "image/png", true)
  end

  # Matches a relative Active Storage proxy path for a variant.
  ACTIVE_STORAGE_VARIANT_PATH = %r{\A/rails/active_storage/representations/proxy/[^/]+/[^/]+/[^/]+\z}

  def assert_unauthorized
    assert_response :unauthorized
    assert_match(/Bearer/, response.headers["WWW-Authenticate"])
    assert json.dig("errors", "base").present?
  end
end

ActionDispatch::IntegrationTest.include(ApiTestHelpers)

# Rate-limit counters (config.x.rate_limit_store) must not leak between tests.
ActionDispatch::IntegrationTest.setup { Rails.configuration.x.rate_limit_store.clear }

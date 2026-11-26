# Settings for authentication: short-lived JWT access tokens (AccessToken) sent
# as "Authorization: Bearer ...", and rotating refresh tokens (RefreshToken)
# sent in an httpOnly cookie that only /api/v1/auth/* receives.
Rails.application.configure do
  auth = config.x.auth

  # Access tokens (HS256 JWT). iss/aud are checked on every request.
  auth.issuer = "blog-api"
  auth.audience = "blog-ui"
  auth.access_token_ttl = 15.minutes

  # HS256 key. Development and production read it from the encrypted
  # credentials (jwt.access_token_secret). Tests derive one from
  # secret_key_base instead, so they also run in CI, which has no master key.
  auth.access_token_secret =
    if Rails.env.test?
      Rails.application.key_generator.generate_key("jwt access token", 64)
    else
      Rails.application.credentials.dig(:jwt, :access_token_secret)
    end

  # Refresh tokens. Each one is valid for 30 days from when it was issued;
  # every refresh replaces it with a new one.
  auth.refresh_token_ttl = 30.days
  auth.refresh_cookie_name = "refresh_token"
  auth.refresh_cookie_path = "/api/v1/auth"
  # Rails drops Secure cookies on plain-HTTP requests, so production also needs
  # config.assume_ssl (TLS ends at the proxy in front of the container).
  auth.refresh_cookie_secure = Rails.env.production?

  # The endpoints authenticated by the cookie (refresh, logout) accept only
  # requests whose Origin header is in this list. That means the frontend's
  # origin, not the API's: in development the browser talks to Vite on :5173,
  # which proxies to Rails. APP_ORIGIN may list several, comma-separated.
  default_origins = Rails.env.production? ? "" : "http://localhost:5173"
  auth.allowed_origins = ENV.fetch("APP_ORIGIN", default_origins)
    .split(",").map { |origin| origin.strip.delete_suffix("/") }.reject(&:empty?).freeze
end

# Fail fast in production instead of booting and rejecting every login.
# SECRET_KEY_BASE_DUMMY is set by build steps that boot without real secrets.
if Rails.env.production? && ENV["SECRET_KEY_BASE_DUMMY"].blank?
  auth = Rails.application.config.x.auth
  raise "jwt.access_token_secret is missing from the Rails credentials (is RAILS_MASTER_KEY set?)" if auth.access_token_secret.blank?
  raise "APP_ORIGIN is not set: the frontend's origin, e.g. https://blog.example.com" if auth.allowed_origins.empty?
end

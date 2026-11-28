require "test_helper"

class Api::V1::AuthTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
  end

  def signup(user_params, headers: origin_headers)
    post api_v1_signup_path, params: { user: user_params }, headers: headers, as: :json
  end

  def login(email: "alice@example.com", password: "password123", headers: origin_headers)
    post api_v1_login_path, params: { email: email, password: password }, headers: headers, as: :json
  end

  def refresh(headers: origin_headers)
    post api_v1_auth_refresh_path, headers: headers, as: :json
  end

  def logout(headers: origin_headers)
    delete api_v1_auth_logout_path, headers: headers, as: :json
  end

  def logout_everywhere(access_token)
    delete api_v1_auth_sessions_path, headers: auth_headers(access_token), as: :json
  end

  def get_me(access_token)
    get api_v1_me_path, headers: auth_headers(access_token), as: :json
  end

  # Body { access_token, expires_in, user }, no caching, and a refresh cookie.
  def assert_session_response(user)
    assert_equal %w[access_token expires_in user], json.keys.sort
    assert_equal 900, json["expires_in"]
    assert_equal user.id, json.dig("user", "id")
    assert_equal user, AccessToken.authenticate(json["access_token"])
    assert_equal "no-store", response.headers["Cache-Control"]
    assert refresh_cookie.present?
  end

  def assert_refresh_cookie_cleared
    assert_match(/\A#{REFRESH_COOKIE}=;/, refresh_set_cookie)
    assert_includes refresh_set_cookie_attributes, "path=/api/v1/auth"
    assert_includes refresh_set_cookie_attributes, "expires=thu, 01 jan 1970 00:00:00 gmt"
    assert_nil refresh_cookie
  end

  def with_auth_config(**settings)
    config = Rails.configuration.x.auth
    originals = settings.keys.index_with { |key| config.public_send(key) }
    settings.each { |key, value| config.public_send("#{key}=", value) }
    yield
  ensure
    originals.each { |key, value| config.public_send("#{key}=", value) }
  end

  # --- POST /api/v1/signup ---------------------------------------------------

  test "signup creates a user, returns an access token and sets the refresh cookie" do
    assert_difference [ "User.count", "RefreshToken.count" ], 1 do
      signup({ username: " New_User1 ", email: " New@Example.com ", password: "password123", password_confirmation: "password123" })
    end

    assert_response :created
    user = User.find_by!(email: "new@example.com")
    assert_session_response(user)
    assert_equal %w[avatar created_at email email_verified_at id username], json["user"].keys.sort
    assert_equal "New_User1", json.dig("user", "username")
    assert_nil json.dig("user", "avatar")
    assert_nil json.dig("user", "email_verified_at")
    assert_enqueued_email_with UserMailer, :email_verification, args: [ user ]

    # The refresh token is stored only as a digest.
    assert_nil RefreshToken.find_by(token_digest: refresh_cookie)
    assert RefreshToken.find_by(token_digest: RefreshToken.digest(refresh_cookie))

    # The access token works, but writing needs a verified email first.
    access_token = json["access_token"]
    post api_v1_articles_path, params: { article: { title: "Hi", body: "Long enough body" } }, headers: auth_headers(access_token), as: :json
    assert_response :forbidden
    assert json.dig("errors", "email_verification").present?

    user.verify_email!
    post api_v1_articles_path, params: { article: { title: "Hi", body: "Long enough body" } }, headers: auth_headers(access_token), as: :json
    assert_response :created
  end

  test "signup returns 422 for a duplicate email (case-insensitive)" do
    assert_no_difference [ "User.count", "RefreshToken.count" ] do
      signup({ email: "ALICE@example.com", password: "password123" })
    end
    assert_response :unprocessable_content
    assert_equal [ "has already been taken" ], json.dig("errors", "email")
    assert_nil refresh_set_cookie
    assert_no_enqueued_emails
  end

  test "signup returns 422 for invalid email, short password and confirmation mismatch" do
    signup({ email: "not-an-email", password: "short", password_confirmation: "other" })

    assert_response :unprocessable_content
    assert_includes json.dig("errors", "email"), "is invalid"
    assert_includes json.dig("errors", "password"), "is too short (minimum is 8 characters)"
    assert_includes json.dig("errors", "password_confirmation"), "doesn't match Password"
  end

  test "signup returns 422 when password is blank" do
    signup({ email: "x@example.com" })
    assert_response :unprocessable_content
    assert_includes json.dig("errors", "password"), "can't be blank"
  end

  test "signup requires a username" do
    assert_no_difference "User.count" do
      signup({ email: "x@example.com", password: "password123" })
    end
    assert_response :unprocessable_content
    assert_equal [ "can't be blank" ], json.dig("errors", "username")
  end

  test "signup rejects a username taken with different case" do
    assert_no_difference "User.count" do
      signup({ username: "ALICE", email: "x@example.com", password: "password123" })
    end
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "username" => [ "has already been taken" ] } }, json)
  end

  test "signup validates username length and characters" do
    signup({ username: "ab", email: "x@example.com", password: "password123" })
    assert_equal [ "is too short (minimum is 3 characters)" ], json.dig("errors", "username")

    signup({ username: "a" * 31, email: "x@example.com", password: "password123" })
    assert_equal [ "is too long (maximum is 30 characters)" ], json.dig("errors", "username")

    signup({ username: "no-dashes.or spaces", email: "x@example.com", password: "password123" })
    assert_response :unprocessable_content
    assert_equal [ "may only contain letters, digits and underscores" ], json.dig("errors", "username")
  end

  test "signup returns 400 when the user param is missing" do
    post api_v1_signup_path, params: { email: "x@example.com" }, headers: origin_headers, as: :json
    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "user")
  end

  # --- POST /api/v1/login ----------------------------------------------------

  test "login with valid credentials returns an access token and sets the refresh cookie" do
    assert_difference "RefreshToken.count", 1 do
      login(email: "Alice@Example.com")
    end
    assert_response :ok
    assert_session_response(@alice)

    get_me(json["access_token"])
    assert_response :ok
  end

  test "every login starts a separate session" do
    login
    first = json["access_token"]
    login
    second = json["access_token"]

    assert_not_equal AccessToken.decode(first).session_id, AccessToken.decode(second).session_id
    assert_equal 2, @alice.refresh_tokens.distinct.count(:family_id)
  end

  test "login with a wrong password returns 401 and sets no cookie" do
    assert_no_difference "RefreshToken.count" do
      login(password: "wrong-password")
    end
    assert_response :unauthorized
    assert_equal [ "Invalid email or password" ], json.dig("errors", "base")
    assert_nil refresh_set_cookie
  end

  test "login with an unknown email returns 401" do
    login(email: "nobody@example.com")
    assert_response :unauthorized
  end

  test "login with a null byte in the email returns 400, not 500" do
    login(email: "alice\u0000@example.com")
    assert_response :bad_request
    assert_equal [ "contains invalid characters" ], json.dig("errors", "email")
  end

  test "login without a password returns 400" do
    post api_v1_login_path, params: { email: "alice@example.com" }, headers: origin_headers, as: :json
    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "password")
  end

  # --- The refresh cookie ------------------------------------------------------

  test "the refresh cookie is httpOnly, SameSite=Strict, scoped to /api/v1/auth and lasts 30 days" do
    login

    assert_match(/\A#{REFRESH_COOKIE}=[A-Za-z0-9_-]{43};/, refresh_set_cookie)
    assert_includes refresh_set_cookie_attributes, "path=/api/v1/auth"
    assert_includes refresh_set_cookie_attributes, "httponly"
    assert_includes refresh_set_cookie_attributes, "samesite=strict"
    assert_not_includes refresh_set_cookie_attributes, "secure", "plain HTTP in development and test"
    assert_in_delta 30.days.from_now, cookies.get_cookie(REFRESH_COOKIE).expires, 5.seconds
  end

  test "the refresh cookie is Secure when configured, as in production" do
    with_auth_config(refresh_cookie_secure: true) do
      https!
      login
      assert_includes refresh_set_cookie_attributes, "secure"
    end
  end

  test "the browser sends the refresh cookie only to /api/v1/auth/*" do
    login
    get_me(json["access_token"])
    assert_response :ok
    assert_nil request.cookies[REFRESH_COOKIE]

    refresh
    assert_response :ok
    assert request.cookies[REFRESH_COOKIE].present?
  end

  # --- Origin checks -------------------------------------------------------------

  test "signup and login reject a missing or foreign Origin" do
    [ {}, origin_headers("https://evil.example"), origin_headers("http://localhost:5173.evil.example"),
      origin_headers("null"), origin_headers("http://localhost:3000") ].each do |headers|
      assert_no_difference [ "User.count", "RefreshToken.count" ] do
        signup({ username: "mallory", email: "m@example.com", password: "password123" }, headers: headers)
        assert_response :forbidden
        assert_equal({ "errors" => { "base" => [ "Request origin not allowed" ] } }, json)

        login(headers: headers)
        assert_response :forbidden
        assert_nil refresh_set_cookie
      end
    end
  end

  test "refresh and logout reject a missing or foreign Origin and leave the session alone" do
    login
    access_token = json["access_token"]
    cookie = refresh_cookie

    [ {}, origin_headers("https://evil.example") ].each do |headers|
      refresh(headers: headers)
      assert_response :forbidden
      logout(headers: headers)
      assert_response :forbidden
      assert_nil refresh_set_cookie
    end

    assert_equal cookie, refresh_cookie
    get_me(access_token)
    assert_response :ok
    refresh
    assert_response :ok
  end

  test "allowed origins come from the configuration" do
    with_auth_config(allowed_origins: [ "https://blog.example.com" ]) do
      login
      assert_response :forbidden
      login(headers: origin_headers("https://blog.example.com"))
      assert_response :ok
    end
  end

  # --- POST /api/v1/auth/refresh -----------------------------------------------

  test "refresh rotates the refresh token and returns a new access token" do
    login
    first_cookie = refresh_cookie
    first_access = json["access_token"]

    assert_difference "RefreshToken.count", 1 do
      refresh
    end

    assert_response :ok
    assert_session_response(@alice)
    assert_not_equal first_cookie, refresh_cookie
    assert_not_equal first_access, json["access_token"]
    assert RefreshToken.find_by(token_digest: RefreshToken.digest(first_cookie)).revoked?
    assert_equal AccessToken.decode(first_access).session_id, AccessToken.decode(json["access_token"]).session_id

    # The previous access token stays valid until it expires: same session.
    get_me(first_access)
    assert_response :ok
  end

  test "an expired access token can be replaced through refresh" do
    login
    old_access = json["access_token"]

    travel 15.minutes + 1.second
    get_me(old_access)
    assert_unauthorized

    refresh
    assert_response :ok
    get_me(json["access_token"])
    assert_response :ok
  end

  test "refresh without a cookie returns 401" do
    refresh
    assert_unauthorized
    assert_equal [ "Invalid, expired or revoked refresh token: log in again" ], json.dig("errors", "base")
  end

  test "refresh with an unknown token returns 401 and clears the cookie" do
    use_refresh_cookie("not-a-real-token")
    refresh
    assert_unauthorized
    assert_refresh_cookie_cleared
  end

  test "refresh with an expired refresh token returns 401" do
    login
    # A browser drops the cookie when it expires; this checks the server-side
    # expiry for a client that sends it anyway.
    RefreshToken.find_by!(token_digest: RefreshToken.digest(refresh_cookie)).update!(expires_at: 1.second.ago)

    refresh
    assert_unauthorized
    assert_refresh_cookie_cleared
  end

  test "the refresh cookie expires in the browser after 30 days" do
    login
    travel 30.days + 1.second
    refresh
    assert_unauthorized
    assert_nil request.cookies[REFRESH_COOKIE], "an expired cookie is not sent"
  end

  test "reusing a rotated refresh token revokes the whole session" do
    login
    stolen = refresh_cookie
    refresh # the legitimate client rotates first
    current_cookie = refresh_cookie
    current_access = json["access_token"]
    other_session_access = access_token_for(@alice)

    use_refresh_cookie(stolen)
    refresh
    assert_unauthorized
    assert_refresh_cookie_cleared

    # The session is dead for both the attacker and the legitimate client...
    use_refresh_cookie(current_cookie)
    refresh
    assert_unauthorized
    get_me(current_access)
    assert_unauthorized

    # ...but the user's other sessions are not affected.
    get_me(other_session_access)
    assert_response :ok
  end

  # --- DELETE /api/v1/auth/logout ----------------------------------------------

  test "logout revokes the session, its access token at once, and clears the cookie" do
    other_session_access = access_token_for(@alice)
    login
    access_token = json["access_token"]
    cookie = refresh_cookie

    logout
    assert_response :no_content
    assert_empty response.body
    assert_refresh_cookie_cleared

    get_me(access_token)
    assert_unauthorized
    use_refresh_cookie(cookie)
    refresh
    assert_unauthorized

    get_me(other_session_access)
    assert_response :ok
  end

  test "logout without a cookie or with an unknown one still succeeds and clears the cookie" do
    logout
    assert_response :no_content
    assert_nil refresh_cookie

    use_refresh_cookie("not-a-real-token")
    logout
    assert_response :no_content
    assert_refresh_cookie_cleared
  end

  test "the old logout path is gone" do
    assert_raises(NameError) { api_v1_logout_path }
  end

  # --- DELETE /api/v1/auth/sessions (log out everywhere) -------------------------

  test "log out everywhere revokes every session of the user" do
    login
    access_token = json["access_token"]
    cookie = refresh_cookie
    other_session_access = access_token_for(@alice)
    bob_access = access_token_for(users(:bob))

    logout_everywhere(access_token)
    assert_response :no_content
    assert_refresh_cookie_cleared
    assert_equal 1, @alice.reload.token_version

    get_me(access_token)
    assert_unauthorized
    get_me(other_session_access)
    assert_unauthorized
    use_refresh_cookie(cookie)
    refresh
    assert_unauthorized

    get_me(bob_access)
    assert_response :ok

    login
    get_me(json["access_token"])
    assert_response :ok
  end

  test "log out everywhere requires an access token, not just the cookie" do
    login
    delete api_v1_auth_sessions_path, headers: origin_headers, as: :json
    assert_unauthorized
    assert_equal 0, @alice.reload.token_version
  end

  # --- Access tokens on protected endpoints ------------------------------------

  test "expired, tampered, wrong-algorithm and wrong-audience access tokens are rejected" do
    valid = access_token_for(@alice)
    payload = JWT.decode(valid, nil, false).first
    header, _body, signature = valid.split(".")
    secret = Rails.configuration.x.auth.access_token_secret
    b64 = ->(hash) { Base64.urlsafe_encode64(hash.to_json, padding: false) }

    {
      "tampered payload" => [ header, b64.(payload.merge("sub" => users(:bob).id.to_s)), signature ].join("."),
      "tampered signature" => "#{header}.#{b64.(payload)}.#{signature.reverse}",
      "alg none" => "#{b64.({ alg: "none", typ: "JWT" })}.#{b64.(payload)}.",
      "RS256" => JWT.encode(payload, OpenSSL::PKey::RSA.generate(2048), "RS256"),
      "HS512" => JWT.encode(payload, secret, "HS512"),
      "wrong audience" => JWT.encode(payload.merge("aud" => "someone-else"), secret, "HS256"),
      "wrong issuer" => JWT.encode(payload.merge("iss" => "someone-else"), secret, "HS256"),
      "other secret" => JWT.encode(payload, SecureRandom.bytes(64), "HS256")
    }.each do |name, token|
      get_me(token)
      assert_response :unauthorized, name
      assert_unauthorized
    end

    get_me(valid)
    assert_response :ok

    travel 15.minutes + 1.second
    get_me(valid)
    assert_unauthorized
  end

  test "a missing, malformed or non-Bearer authorization header returns 401" do
    get api_v1_me_path, as: :json
    assert_unauthorized

    get_me("not-a-real-token")
    assert_unauthorized

    get api_v1_me_path, headers: { "Authorization" => "Basic ZGhoOnNlY3JldA==" }, as: :json
    assert_unauthorized
  end

  test "a refresh token is not accepted as an access token" do
    login
    get_me(refresh_cookie)
    assert_unauthorized
  end
end

require "test_helper"

class Api::V1::AuthTest < ActionDispatch::IntegrationTest
  # --- POST /api/v1/signup ---------------------------------------------------

  test "signup creates a user and returns a working token" do
    assert_difference [ "User.count", "ApiToken.count" ], 1 do
      post api_v1_signup_path, params: { user: { username: " New_User1 ", email: " New@Example.com ", password: "password123", password_confirmation: "password123" } }, as: :json
    end

    assert_response :created
    assert_equal %w[avatar created_at email id username], json["user"].keys.sort
    assert_equal "new@example.com", json.dig("user", "email")
    assert_equal "New_User1", json.dig("user", "username")
    assert_nil json.dig("user", "avatar")
    assert_equal "Bearer", json["token_type"]
    assert json["token"].present?
    assert json["expires_at"].present?
    assert_nil json["user"]["password_digest"]

    # The token is stored only as a digest, and it authenticates.
    assert_nil ApiToken.find_by(token_digest: json["token"])
    post api_v1_articles_path, params: { article: { title: "Hi", body: "Long enough body" } }, headers: auth_headers(json["token"]), as: :json
    assert_response :created
  end

  test "signup returns 422 for a duplicate email (case-insensitive)" do
    assert_no_difference "User.count" do
      post api_v1_signup_path, params: { user: { email: "ALICE@example.com", password: "password123" } }, as: :json
    end
    assert_response :unprocessable_content
    assert_equal [ "has already been taken" ], json.dig("errors", "email")
  end

  test "signup returns 422 for invalid email, short password and confirmation mismatch" do
    post api_v1_signup_path, params: { user: { email: "not-an-email", password: "short", password_confirmation: "other" } }, as: :json

    assert_response :unprocessable_content
    assert_includes json.dig("errors", "email"), "is invalid"
    assert_includes json.dig("errors", "password"), "is too short (minimum is 8 characters)"
    assert_includes json.dig("errors", "password_confirmation"), "doesn't match Password"
  end

  test "signup returns 422 when password is blank" do
    post api_v1_signup_path, params: { user: { email: "x@example.com" } }, as: :json
    assert_response :unprocessable_content
    assert_includes json.dig("errors", "password"), "can't be blank"
  end

  test "signup requires a username" do
    assert_no_difference "User.count" do
      post api_v1_signup_path, params: { user: { email: "x@example.com", password: "password123" } }, as: :json
    end
    assert_response :unprocessable_content
    assert_equal [ "can't be blank" ], json.dig("errors", "username")
  end

  test "signup rejects a username taken with different case" do
    assert_no_difference "User.count" do
      post api_v1_signup_path, params: { user: { username: "ALICE", email: "x@example.com", password: "password123" } }, as: :json
    end
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "username" => [ "has already been taken" ] } }, json)
  end

  test "signup validates username length and characters" do
    post api_v1_signup_path, params: { user: { username: "ab", email: "x@example.com", password: "password123" } }, as: :json
    assert_equal [ "is too short (minimum is 3 characters)" ], json.dig("errors", "username")

    post api_v1_signup_path, params: { user: { username: "a" * 31, email: "x@example.com", password: "password123" } }, as: :json
    assert_equal [ "is too long (maximum is 30 characters)" ], json.dig("errors", "username")

    post api_v1_signup_path, params: { user: { username: "no-dashes.or spaces", email: "x@example.com", password: "password123" } }, as: :json
    assert_response :unprocessable_content
    assert_equal [ "may only contain letters, digits and underscores" ], json.dig("errors", "username")
  end

  test "signup returns 400 when the user param is missing" do
    post api_v1_signup_path, params: { email: "x@example.com" }, as: :json
    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "user")
  end

  # --- POST /api/v1/login ----------------------------------------------------

  test "login with valid credentials returns a token" do
    assert_difference "ApiToken.count", 1 do
      post api_v1_login_path, params: { email: "Alice@Example.com", password: "password123" }, as: :json
    end
    assert_response :ok
    assert_equal users(:alice).id, json.dig("user", "id")
    assert json["token"].present?
  end

  test "login with a wrong password returns 401" do
    post api_v1_login_path, params: { email: "alice@example.com", password: "wrong-password" }, as: :json
    assert_response :unauthorized
    assert_equal [ "Invalid email or password" ], json.dig("errors", "base")
  end

  test "login with an unknown email returns 401" do
    post api_v1_login_path, params: { email: "nobody@example.com", password: "password123" }, as: :json
    assert_response :unauthorized
  end

  test "login with a null byte in the email returns 400, not 500" do
    post api_v1_login_path, params: { email: "alice\u0000@example.com", password: "password123" }, as: :json
    assert_response :bad_request
    assert_equal [ "contains invalid characters" ], json.dig("errors", "email")
  end

  test "login without a password returns 400" do
    post api_v1_login_path, params: { email: "alice@example.com" }, as: :json
    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "password")
  end

  # --- DELETE /api/v1/logout -------------------------------------------------

  test "logout revokes only the current token" do
    token = ApiToken.issue!(users(:alice)).token
    other = ApiToken.issue!(users(:alice)).token

    assert_difference "ApiToken.count", -1 do
      delete api_v1_logout_path, headers: auth_headers(token), as: :json
    end
    assert_response :no_content
    assert_empty response.body

    # Revoked token no longer works...
    delete api_v1_logout_path, headers: auth_headers(token), as: :json
    assert_unauthorized

    # ...but the user's other session still does.
    delete api_v1_logout_path, headers: auth_headers(other), as: :json
    assert_response :no_content
  end

  test "logout without a token returns 401" do
    delete api_v1_logout_path, as: :json
    assert_unauthorized
  end

  test "an invalid token returns 401" do
    delete api_v1_logout_path, headers: auth_headers("not-a-real-token"), as: :json
    assert_unauthorized
  end

  test "an expired token returns 401" do
    api_token = ApiToken.issue!(users(:alice))
    api_token.update!(expires_at: 1.minute.ago)

    delete api_v1_logout_path, headers: auth_headers(api_token.token), as: :json
    assert_unauthorized
  end

  test "a non-Bearer authorization header returns 401" do
    delete api_v1_logout_path, headers: { "Authorization" => "Basic ZGhoOnNlY3JldA==" }, as: :json
    assert_unauthorized
  end
end

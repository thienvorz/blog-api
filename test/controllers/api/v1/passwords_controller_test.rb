require "test_helper"

class Api::V1::PasswordsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @current_session = RefreshToken.issue!(@alice)
    @current = access_token_for(@alice, session: @current_session)
    @other_session = RefreshToken.issue!(@alice)
    @other = access_token_for(@alice, session: @other_session)
    @bob = access_token_for(users(:bob))
  end

  def change_password(params, token: @current)
    patch api_v1_me_password_path, params: params, headers: auth_headers(token), as: :json
  end

  def get_me(token)
    get api_v1_me_path, headers: auth_headers(token), as: :json
  end

  def assert_nothing_revoked
    assert_equal 0, @alice.reload.token_version
    assert_equal 2, @alice.refresh_tokens.active.count
    assert_nil refresh_set_cookie
    get_me(@current)
    assert_response :ok
  end

  test "changes the password, invalidates every existing token at once and starts a new session" do
    change_password({ current_password: "password123", password: "new-password", password_confirmation: "new-password" })

    assert_response :ok
    assert_equal %w[access_token expires_in user], json.keys.sort
    assert_equal @alice.id, json.dig("user", "id")
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_includes refresh_set_cookie_attributes, "path=/api/v1/auth"
    assert_includes refresh_set_cookie_attributes, "httponly"
    new_access = json["access_token"]
    assert @alice.reload.authenticate("new-password")
    assert_not @alice.authenticate("password123")
    assert_equal 1, @alice.token_version

    # Every access token issued before is rejected immediately, including the
    # one used for the change...
    get_me(@current)
    assert_unauthorized
    get_me(@other)
    assert_unauthorized
    # ...and so is every old refresh token.
    assert_nil RefreshToken.rotate(@other_session.token)
    assert_nil RefreshToken.rotate(@current_session.token)

    # This device continues with the new session: access token and cookie.
    new_session = @alice.refresh_tokens.active.sole
    assert_equal new_session.token_digest, RefreshToken.digest(refresh_cookie)
    get_me(new_access)
    assert_response :ok
    post api_v1_auth_refresh_path, headers: origin_headers, as: :json
    assert_response :ok

    # Other users are untouched.
    get_me(@bob)
    assert_response :ok

    post api_v1_login_path, params: { email: "alice@example.com", password: "new-password" }, headers: origin_headers, as: :json
    assert_response :ok
  end

  test "returns 422 and keeps everything when current_password is wrong or missing" do
    [ { current_password: "wrong", password: "new-password" }, { password: "new-password" } ].each do |params|
      change_password(params)

      assert_response :unprocessable_content
      assert_equal({ "errors" => { "current_password" => [ "is incorrect" ] } }, json)
    end
    assert @alice.reload.authenticate("password123")
    assert_nothing_revoked
  end

  test "returns 422 for a blank new password" do
    change_password({ current_password: "password123", password: "" })

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "password" => [ "can't be blank" ] } }, json)
    assert_nothing_revoked
  end

  test "returns 422 for a too-short password or a confirmation mismatch, without revoking tokens" do
    change_password({ current_password: "password123", password: "short", password_confirmation: "other" })

    assert_response :unprocessable_content
    assert_equal [ "is too short (minimum is 8 characters)" ], json.dig("errors", "password")
    assert_equal [ "doesn't match Password" ], json.dig("errors", "password_confirmation")
    assert @alice.reload.authenticate("password123")
    assert_nothing_revoked
  end

  test "requires authentication" do
    patch api_v1_me_password_path, params: { current_password: "password123", password: "new-password" }, as: :json
    assert_unauthorized
  end
end

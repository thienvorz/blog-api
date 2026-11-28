require "test_helper"

class Api::V1::PasswordResetsControllerTest < ActionDispatch::IntegrationTest
  setup { @alice = users(:alice) }

  def forgot(email, headers: {})
    post api_v1_password_forgot_path, params: { email: email }, headers: headers, as: :json
  end

  def reset(token, password = "new-password1", **extra)
    post api_v1_password_reset_path, params: { token: token, password: password, **extra }, as: :json
  end

  def reset_token(user = @alice) = user.generate_token_for(:password_reset)

  def assert_invalid_token
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "token" => [ "is invalid or has expired" ] } }, json)
  end

  # --- POST /api/v1/password/forgot -------------------------------------------

  test "forgot emails a reset link to an existing account" do
    assert_enqueued_email_with UserMailer, :password_reset, args: [ @alice ] do
      forgot(" ALICE@example.com ")
    end

    assert_response :accepted
    assert_equal({ "message" => Api::V1::PasswordResetsController::FORGOT_MESSAGE }, json)
  end

  test "forgot answers exactly the same for an unknown email and sends nothing" do
    forgot("alice@example.com")
    known = [ response.status, response.body, response.headers.slice("content-type", "cache-control") ]

    assert_no_enqueued_emails do
      forgot("nobody@example.com")
    end

    assert_equal known, [ response.status, response.body, response.headers.slice("content-type", "cache-control") ]
  end

  test "forgot treats a non-string email like an unknown one" do
    assert_no_enqueued_emails do
      forgot({ "email" => "alice@example.com" })
    end

    assert_response :accepted
  end

  test "forgot also sends to an unverified account" do
    assert_enqueued_email_with UserMailer, :password_reset, args: [ users(:unverified) ] do
      forgot("unverified@example.com")
    end
  end

  test "forgot without an email is a 400" do
    post api_v1_password_forgot_path, params: {}, as: :json

    assert_response :bad_request
    assert_equal({ "errors" => { "email" => [ "is missing" ] } }, json)
  end

  test "forgot needs no Origin header and no login" do
    forgot("alice@example.com", headers: { "Origin" => "https://evil.example" })

    assert_response :accepted
  end

  test "forgot allows 3 requests per email per hour, whether or not the account exists" do
    %w[alice@example.com nobody@example.com].each do |email|
      3.times do
        forgot(email)
        assert_response :accepted
      end

      forgot(email.upcase)
      assert_response :too_many_requests
      assert_equal({ "errors" => { "base" => [ "Too many requests: try again later" ] } }, json)
      assert_equal "3600", response.headers["Retry-After"]
    end

    forgot("bob@example.com")
    assert_response :accepted

    travel 1.hour + 1.second
    forgot("alice@example.com")
    assert_response :accepted
  end

  test "forgot allows 20 requests per IP in 15 minutes" do
    20.times { |i| forgot("user#{i}@example.com") }
    assert_response :accepted

    forgot("one-more@example.com")
    assert_response :too_many_requests
    assert_equal "900", response.headers["Retry-After"]
  end

  test "a rate-limited forgot sends nothing" do
    3.times { forgot("alice@example.com") }

    assert_no_enqueued_emails do
      forgot("alice@example.com")
    end
  end

  test "the rate-limit key for an email is a hash, not the address" do
    forgot("alice@example.com")

    keys = Rails.configuration.x.rate_limit_store.instance_variable_get(:@data).keys
    assert keys.any? { |key| key.include?(OpenSSL::Digest::SHA256.hexdigest("alice@example.com")) }, keys.inspect
    assert keys.none? { |key| key.include?("alice") }, keys.inspect
  end

  # --- POST /api/v1/password/reset --------------------------------------------

  test "reset sets the new password and answers 204" do
    reset(reset_token, "new-password1", password_confirmation: "new-password1")

    assert_response :no_content
    assert_empty response.body
    assert User.authenticate_by(email: "alice@example.com", password: "new-password1")
    assert_nil User.authenticate_by(email: "alice@example.com", password: "password123")
  end

  test "reset signs the user out everywhere" do
    session = RefreshToken.issue!(@alice)
    access_token = access_token_for(@alice, session: session)
    other_session = RefreshToken.issue!(@alice)

    reset(reset_token)
    assert_response :no_content

    assert_equal 1, @alice.reload.token_version
    assert session.reload.revoked?
    assert other_session.reload.revoked?
    get api_v1_me_path, headers: auth_headers(access_token), as: :json
    assert_unauthorized
  end

  test "the new password works for login" do
    reset(reset_token)

    post api_v1_login_path, params: { email: "alice@example.com", password: "new-password1" }, headers: origin_headers, as: :json
    assert_response :ok
  end

  test "a reset token works once" do
    token = reset_token

    reset(token, "new-password1")
    assert_response :no_content

    reset(token, "new-password2")
    assert_invalid_token
    assert User.authenticate_by(email: "alice@example.com", password: "new-password1")
  end

  test "reset rejects expired, tampered, foreign-purpose and malformed tokens" do
    token = reset_token
    travel User::PASSWORD_RESET_TOKEN_TTL + 1.second do
      reset(token)
      assert_invalid_token
    end

    [ "#{token}x", "garbage", users(:unverified).generate_token_for(:email_verification) ].each do |bad|
      reset(bad)
      assert_invalid_token
    end

    reset({ "nested" => token })
    assert_invalid_token

    assert @alice.reload.authenticate("password123")
    assert_equal 0, @alice.token_version
  end

  test "reset without a token is a 400" do
    post api_v1_password_reset_path, params: { password: "new-password1" }, as: :json

    assert_response :bad_request
    assert_equal({ "errors" => { "token" => [ "is missing" ] } }, json)
  end

  test "reset rejects a blank, short or unconfirmed password and keeps the token usable" do
    token = reset_token

    [ nil, "", { "x" => "y" } ].each do |password|
      reset(token, password)
      assert_response :unprocessable_content
      assert_equal({ "errors" => { "password" => [ "can't be blank" ] } }, json)
    end

    reset(token, "short")
    assert_response :unprocessable_content
    assert json.dig("errors", "password").present?

    reset(token, "new-password1", password_confirmation: "different1")
    assert_response :unprocessable_content
    assert_equal [ "doesn't match Password" ], json.dig("errors", "password_confirmation")

    assert @alice.reload.authenticate("password123")
    assert_equal 0, @alice.token_version

    reset(token, "new-password1")
    assert_response :no_content
  end

  test "reset verifies the email of an unverified user, and keeps an existing verification" do
    user = users(:unverified)

    reset(reset_token(user))

    assert_response :no_content
    assert user.reload.email_verified?

    reset(reset_token(@alice))
    assert_equal Time.utc(2026, 1, 1), @alice.reload.email_verified_at
  end

  test "reset allows 10 requests per IP in 15 minutes" do
    10.times { reset("garbage") }
    assert_invalid_token

    reset(reset_token)
    assert_response :too_many_requests
    assert_equal "900", response.headers["Retry-After"]
    assert @alice.reload.authenticate("password123")
  end

  test "the forgot and reset limits are counted separately" do
    20.times { |i| forgot("user#{i}@example.com") }

    reset(reset_token)
    assert_response :no_content
  end
end

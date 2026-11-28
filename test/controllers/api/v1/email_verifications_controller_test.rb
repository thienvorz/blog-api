require "test_helper"

class Api::V1::EmailVerificationsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = users(:unverified) }

  def verify(token)
    post api_v1_email_verify_path, params: { token: token }, as: :json
  end

  def resend(user = @user)
    post api_v1_me_email_verification_path, headers: auth_headers(user), as: :json
  end

  def verification_token(user = @user) = user.generate_token_for(:email_verification)

  def assert_invalid_token
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "token" => [ "is invalid or has expired" ] } }, json)
  end

  # --- POST /api/v1/email/verify ----------------------------------------------

  test "verify marks the email as verified and answers 204" do
    freeze_time
    verify(verification_token)

    assert_response :no_content
    assert_empty response.body
    assert_equal Time.current, @user.reload.email_verified_at
  end

  test "verify needs no login, cookie or Origin, and keeps the sessions" do
    session = RefreshToken.issue!(@user)

    post api_v1_email_verify_path, params: { token: verification_token }, headers: { "Origin" => "https://evil.example" }, as: :json

    assert_response :no_content
    assert_not session.reload.revoked?
    assert_equal 0, @user.reload.token_version
  end

  test "/me shows the verification afterwards" do
    verify(verification_token)
    get api_v1_me_path, headers: auth_headers(@user), as: :json

    assert_equal @user.reload.email_verified_at.as_json, json["email_verified_at"]
  end

  test "a verification token works once" do
    token = verification_token
    verify(token)

    verify(token)

    assert_invalid_token
  end

  test "a verification token for an old address doesn't verify the new one" do
    token = verification_token
    @user.update!(email: "new-address@example.com")

    verify(token)

    assert_invalid_token
    assert_not @user.reload.email_verified?
  end

  test "verify rejects expired, tampered, foreign-purpose and malformed tokens" do
    token = verification_token
    travel User::EMAIL_VERIFICATION_TOKEN_TTL + 1.second do
      verify(token)
      assert_invalid_token
    end

    [ "#{token}x", "garbage", "", @user.generate_token_for(:password_reset) ].each do |bad|
      if bad.empty?
        verify(bad)
        assert_response :bad_request
      else
        verify(bad)
        assert_invalid_token
      end
    end

    verify({ "nested" => token })
    assert_invalid_token

    assert_not @user.reload.email_verified?
  end

  test "verify without a token is a 400" do
    post api_v1_email_verify_path, params: {}, as: :json

    assert_response :bad_request
    assert_equal({ "errors" => { "token" => [ "is missing" ] } }, json)
  end

  # --- POST /api/v1/me/email_verification -------------------------------------

  test "resend emails a new verification link" do
    assert_enqueued_email_with UserMailer, :email_verification, args: [ @user ] do
      resend
    end

    assert_response :accepted
    assert_equal({ "message" => Api::V1::EmailVerificationsController::RESENT_MESSAGE }, json)
  end

  test "resend requires login" do
    assert_no_enqueued_emails do
      post api_v1_me_email_verification_path, as: :json
    end

    assert_unauthorized
  end

  test "resend for a verified email is a 422 and sends nothing" do
    assert_no_enqueued_emails do
      resend(users(:alice))
    end

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "email" => [ "is already verified" ] } }, json)
  end

  test "resend allows 3 requests per user per hour" do
    3.times do
      resend
      assert_response :accepted
    end

    assert_no_enqueued_emails do
      resend
    end
    assert_response :too_many_requests
    assert_equal "3600", response.headers["Retry-After"]

    # Per user: another user isn't affected.
    other = User.create!(username: "other_unverified", email: "other-unverified@example.com", password: "password123")
    resend(other)
    assert_response :accepted

    travel 1.hour + 1.second
    resend
    assert_response :accepted
  end

  test "resend allows 20 requests per IP in 15 minutes" do
    users = 7.times.map { |i| User.create!(username: "unverified_#{i}", email: "unverified-#{i}@example.com", password: "password123") }
    20.times { |i| resend(users[i % 7]) }
    assert_response :accepted

    resend
    assert_response :too_many_requests
    assert_equal "900", response.headers["Retry-After"]
  end

  test "an unauthenticated resend isn't counted" do
    5.times { post api_v1_me_email_verification_path, as: :json }

    resend
    assert_response :accepted
  end
end

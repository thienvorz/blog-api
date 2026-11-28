require "test_helper"

class UserTest < ActiveSupport::TestCase
  def build_user(**attrs)
    User.new(username: "new_user", email: "new@example.com", password: "password123", **attrs)
  end

  test "normalizes email and enforces case-insensitive uniqueness" do
    user = User.new(email: "  ALICE@Example.COM ", password: "password123")
    assert_equal "alice@example.com", user.email
    assert_not user.valid?
    assert_includes user.errors[:email], "has already been taken"
  end

  test "authenticate_by checks the password" do
    assert_equal users(:alice), User.authenticate_by(email: "alice@example.com", password: "password123")
    assert_nil User.authenticate_by(email: "alice@example.com", password: "wrong")
  end

  test "username is required, 3-30 characters of letters, digits and underscores" do
    assert build_user.valid?
    assert build_user(username: "A_b_9").valid?
    assert build_user(username: "a" * 30).valid?

    assert_includes build_user(username: "").tap(&:validate).errors[:username], "can't be blank"
    assert_includes build_user(username: "ab").tap(&:validate).errors[:username], "is too short (minimum is 3 characters)"
    assert_includes build_user(username: "a" * 31).tap(&:validate).errors[:username], "is too long (maximum is 30 characters)"
    [ "has space", "dash-ed", "dot.ted", "émile", "line\nbreak" ].each do |username|
      assert_includes build_user(username: username).tap(&:validate).errors[:username],
                      "may only contain letters, digits and underscores", username.inspect
    end
  end

  test "username keeps its case but is unique case-insensitively" do
    user = build_user(username: "  BOB_builder ")
    assert_equal "BOB_builder", user.username
    assert_not user.valid?
    assert_includes user.errors[:username], "has already been taken"
  end

  test "find_by_username! ignores case" do
    assert_equal users(:bob), User.find_by_username!("BOB_BUILDER")
    assert_raises(ActiveRecord::RecordNotFound) { User.find_by_username!("nobody") }
  end

  test "an avatar is optional and validated like every upload" do
    user = users(:alice)
    user.avatar.attach(io: file_fixture("photo.webp").open, filename: "photo.webp")
    assert user.avatar.attached?

    user.avatar = { io: file_fixture("image.gif").open, filename: "image.gif" }
    assert_not user.valid?
    assert_equal [ "must be a JPEG, PNG or WebP image" ], user.errors[:avatar]
  end

  test "deleting a user keeps their comments on other users' articles, unlinked" do
    comment = comments(:on_bob)
    users(:alice).destroy!
    assert_nil comment.reload.user_id
  end

  test "token_version starts at 0" do
    assert_equal 0, build_user.token_version
    assert_equal 0, users(:alice).token_version
  end

  test "revoke_all_sessions! bumps token_version and revokes all of the user's refresh tokens" do
    alice = users(:alice)
    sessions = [ RefreshToken.issue!(alice), RefreshToken.issue!(alice) ]
    bob_session = RefreshToken.issue!(users(:bob))

    alice.revoke_all_sessions!

    assert_equal 1, alice.token_version
    assert_equal 1, alice.reload.token_version
    assert sessions.all? { |session| session.reload.revoked? }
    assert_not bob_session.reload.revoked?
    assert_equal 0, users(:bob).reload.token_version
  end

  test "deleting a user deletes their refresh tokens" do
    alice = users(:alice)
    first = RefreshToken.issue!(alice)
    RefreshToken.rotate(first.token)

    assert_difference "RefreshToken.count", -2 do
      alice.destroy!
    end
  end

  # --- Email verification ----------------------------------------------------

  test "a new user is not verified; fixtures cover both states" do
    user = build_user
    user.save!

    assert_nil user.email_verified_at
    assert_not user.email_verified?
    assert users(:alice).email_verified?
    assert_not users(:unverified).email_verified?
  end

  test "verify_email! sets email_verified_at once" do
    user = users(:unverified)
    freeze_time

    user.verify_email!
    assert_equal Time.current, user.reload.email_verified_at

    travel 1.hour
    user.verify_email!
    assert_equal 1.hour.ago, user.reload.email_verified_at
  end

  test "changing the email clears the verification" do
    alice = users(:alice)

    alice.update!(email: "alice.new@example.com")

    assert_nil alice.reload.email_verified_at
  end

  test "an email that normalizes to the same address keeps the verification" do
    alice = users(:alice)

    alice.update!(email: " ALICE@example.com ", username: "alice2")

    assert alice.reload.email_verified?
  end

  test "other changes keep the verification" do
    alice = users(:alice)

    alice.update!(username: "alice2", password: "new-password1")

    assert alice.reload.email_verified?
  end

  test "an email change that sets email_verified_at itself keeps that value" do
    alice = users(:alice)
    time = Time.utc(2026, 5, 1)

    alice.update!(email: "alice.new@example.com", email_verified_at: time)

    assert_equal time, alice.reload.email_verified_at
  end

  test "Rails' own password reset token is turned off" do
    assert_not User.token_definitions.key?(:password_reset_token)
    assert_not_respond_to users(:alice), :password_reset_token
    assert_not_respond_to User, :find_by_password_reset_token
  end

  test "email verification token finds the user until it expires" do
    user = users(:unverified)
    token = user.generate_token_for(:email_verification)

    assert_equal user, User.find_by_token_for(:email_verification, token)

    travel User::EMAIL_VERIFICATION_TOKEN_TTL + 1.second
    assert_nil User.find_by_token_for(:email_verification, token)
  end

  test "email verification token works once" do
    user = users(:unverified)
    token = user.generate_token_for(:email_verification)

    User.find_by_token_for(:email_verification, token).verify_email!

    assert_nil User.find_by_token_for(:email_verification, token)
  end

  test "email verification token is tied to the email it was sent to" do
    user = users(:unverified)
    token = user.generate_token_for(:email_verification)

    user.update!(email: "other@example.com")

    assert_nil User.find_by_token_for(:email_verification, token)
    assert_equal user, User.find_by_token_for(:email_verification, user.generate_token_for(:email_verification))
  end

  test "password reset token finds the user until it expires" do
    alice = users(:alice)
    token = alice.generate_token_for(:password_reset)

    assert_equal alice, User.find_by_token_for(:password_reset, token)

    travel User::PASSWORD_RESET_TOKEN_TTL + 1.second
    assert_nil User.find_by_token_for(:password_reset, token)
  end

  test "password reset token stops working once the password changes, even to the same one" do
    alice = users(:alice)
    token = alice.generate_token_for(:password_reset)

    alice.update!(password: "password123")

    assert_nil User.find_by_token_for(:password_reset, token)
  end

  test "password reset token stops working when the email changes" do
    alice = users(:alice)
    token = alice.generate_token_for(:password_reset)

    alice.update!(email: "alice.new@example.com")

    assert_nil User.find_by_token_for(:password_reset, token)
  end

  test "tokens can't be used for the other purpose" do
    user = users(:unverified)

    assert_nil User.find_by_token_for(:password_reset, user.generate_token_for(:email_verification))
    assert_nil User.find_by_token_for(:email_verification, user.generate_token_for(:password_reset))
  end

  test "token payloads reveal only the user id, not the email or the password salt" do
    alice = users(:alice)

    [ :password_reset, :email_verification ].each do |purpose|
      token = alice.generate_token_for(purpose)
      # Signed, not encrypted: the part before "--" is the readable payload.
      payload = Base64.urlsafe_decode64(token.split("--").first.tr("+/", "-_").then { |s| s + "=" * (-s.size % 4) })

      assert_includes payload, alice.id.to_s, purpose
      assert_not_includes payload, "alice@example.com", purpose
      assert_not_includes payload, alice.password_salt.last(10), purpose
    end
  end

  test "find_by_token_for works on a locked relation" do
    alice = users(:alice)
    token = alice.generate_token_for(:password_reset)

    User.transaction do
      assert_equal alice, User.lock.find_by_token_for(:password_reset, token)
    end
  end
end

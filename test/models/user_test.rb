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
end

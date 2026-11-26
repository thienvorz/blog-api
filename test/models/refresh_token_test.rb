require "test_helper"

class RefreshTokenTest < ActiveSupport::TestCase
  setup do
    @alice = users(:alice)
  end

  def family(refresh_token)
    RefreshToken.where(family_id: refresh_token.family_id).order(:id)
  end

  test "issue! returns the plaintext once, stores only its digest and starts a new family" do
    first = RefreshToken.issue!(@alice)
    second = RefreshToken.issue!(@alice)

    assert first.token.present?
    assert_equal RefreshToken.digest(first.token), first.token_digest
    assert_nil RefreshToken.find(first.id).token
    assert_nil RefreshToken.find_by(token_digest: first.token)
    assert_in_delta 30.days.from_now, first.expires_at, 5.seconds
    assert_nil first.parent
    assert_nil first.revoked_at
    assert_match AccessToken::UUID_FORMAT, first.family_id
    assert_not_equal first.family_id, second.family_id
    assert_not_equal first.token, second.token
  end

  test "rotate revokes the used token and returns a new one in the same family" do
    original = RefreshToken.issue!(@alice)
    travel 1.day

    rotated = RefreshToken.rotate(original.token)

    assert rotated.token.present?
    assert_not_equal original.token, rotated.token
    assert_equal original.family_id, rotated.family_id
    assert_equal original, rotated.parent
    assert_equal @alice, rotated.user
    assert_in_delta 30.days.from_now, rotated.expires_at, 5.seconds
    assert original.reload.revoked?
    assert_not rotated.revoked?
    assert_equal [ rotated ], family(original).active.to_a
  end

  test "rotate can be chained" do
    token = RefreshToken.issue!(@alice)
    3.times { token = RefreshToken.rotate(token.token) }

    assert_equal 4, family(token).count
    assert_equal [ token ], family(token).active.to_a
  end

  test "rotate rejects unknown, blank and non-string tokens" do
    [ nil, "", "nope", 42, [ "x" ], { "a" => "b" } ].each do |plaintext|
      assert_nil RefreshToken.rotate(plaintext), plaintext.inspect
    end
  end

  test "rotate rejects an expired token without revoking its family" do
    expired = RefreshToken.issue!(@alice)
    expired.update!(expires_at: 1.second.ago)

    assert_nil RefreshToken.rotate(expired.token)
    assert_nil expired.reload.revoked_at
  end

  test "reusing a rotated token revokes the whole family" do
    first = RefreshToken.issue!(@alice)
    second = RefreshToken.rotate(first.token)
    third = RefreshToken.rotate(second.token)
    other_session = RefreshToken.issue!(@alice)
    bob_session = RefreshToken.issue!(users(:bob))

    assert_nil RefreshToken.rotate(second.token), "reuse of an already-rotated token"

    assert family(first).all?(&:revoked?)
    assert_nil RefreshToken.rotate(third.token), "the newest token of the family no longer works"
    assert_not other_session.reload.revoked?, "the user's other sessions are untouched"
    assert_not bob_session.reload.revoked?
  end

  test "reusing the very first token of a family revokes it too" do
    first = RefreshToken.issue!(@alice)
    second = RefreshToken.rotate(first.token)

    assert_nil RefreshToken.rotate(first.token)
    assert second.reload.revoked?
  end

  test "a revoked token is treated as reuse even after it has expired" do
    first = RefreshToken.issue!(@alice)
    second = RefreshToken.rotate(first.token)
    first.update!(expires_at: 1.second.ago)

    assert_nil RefreshToken.rotate(first.token)
    assert second.reload.revoked?
  end

  test "revoke_session revokes only that session's family" do
    session = RefreshToken.issue!(@alice)
    rotated = RefreshToken.rotate(session.token)
    other_session = RefreshToken.issue!(@alice)

    assert RefreshToken.revoke_session(rotated.token)

    assert family(session).all?(&:revoked?)
    assert_not other_session.reload.revoked?
    assert_nil RefreshToken.rotate(rotated.token)
  end

  test "revoke_session ignores unknown tokens" do
    [ nil, "", "nope", 42 ].each do |plaintext|
      assert_not RefreshToken.revoke_session(plaintext), plaintext.inspect
    end
  end

  test "revoke_all keeps the first revocation time" do
    revoked = RefreshToken.issue!(@alice)
    RefreshToken.revoke_family(revoked.family_id)
    revoked_at = revoked.reload.revoked_at

    travel 1.hour
    @alice.refresh_tokens.revoke_all

    assert_equal revoked_at, revoked.reload.revoked_at
  end

  test "token digests are unique" do
    existing = RefreshToken.issue!(@alice)
    assert_raises(ActiveRecord::RecordNotUnique) do
      RefreshToken.create!(user: @alice, family_id: SecureRandom.uuid, token_digest: existing.token_digest, expires_at: 1.day.from_now)
    end
  end
end

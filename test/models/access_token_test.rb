require "test_helper"

class AccessTokenTest < ActiveSupport::TestCase
  setup do
    @alice = users(:alice)
    @session = RefreshToken.issue!(@alice)
    @config = Rails.configuration.x.auth
  end

  def issue(user = @alice, session: @session)
    AccessToken.encode(user, session_id: session.family_id)
  end

  # The claims AccessToken.encode would produce, for hand-made tokens.
  def valid_payload(**overrides)
    now = Time.current.to_i
    { sub: @alice.id.to_s, iss: @config.issuer, aud: @config.audience, iat: now, exp: now + 900,
      jti: SecureRandom.uuid, ver: @alice.token_version, sid: @session.family_id }.merge(overrides)
  end

  def sign(payload, key: @config.access_token_secret, algorithm: "HS256")
    JWT.encode(payload, key, algorithm)
  end

  def b64(hash)
    Base64.urlsafe_encode64(hash.to_json, padding: false)
  end

  # Correctly signed HS256 token built by hand, for payloads JWT.encode refuses.
  def sign_raw(payload)
    data = "#{b64({ alg: "HS256" })}.#{b64(payload)}"
    signature = OpenSSL::HMAC.digest("SHA256", @config.access_token_secret, data)
    "#{data}.#{Base64.urlsafe_encode64(signature, padding: false)}"
  end

  test "sign_raw produces tokens that verify" do
    assert AccessToken.decode(sign_raw(valid_payload))
  end

  # --- encode / decode ---------------------------------------------------------

  test "encode produces an HS256 JWT with all claims, valid for 15 minutes" do
    token = issue
    payload, header = JWT.decode(token, nil, false) # read without verifying

    assert_equal({ "alg" => "HS256" }, header)
    assert_equal %w[aud exp iat iss jti sid sub ver], payload.keys.sort
    assert_equal @alice.id.to_s, payload["sub"]
    assert_equal "blog-api", payload["iss"]
    assert_equal "blog-ui", payload["aud"]
    assert_equal 0, payload["ver"]
    assert_equal @session.family_id, payload["sid"]
    assert_equal 15.minutes.to_i, payload["exp"] - payload["iat"]
    assert_in_delta Time.current.to_i, payload["iat"], 2
    assert_match AccessToken::UUID_FORMAT, payload["jti"]
    assert_equal 15.minutes, AccessToken.ttl
  end

  test "every token gets a fresh jti" do
    assert_not_equal JWT.decode(issue, nil, false).first["jti"], JWT.decode(issue, nil, false).first["jti"]
  end

  test "decode returns the claims of a valid token" do
    claims = AccessToken.decode(issue)
    assert_equal AccessToken::Claims.new(user_id: @alice.id, version: 0, session_id: @session.family_id), claims
  end

  test "rejects an expired token" do
    token = issue
    travel 15.minutes - 1.second
    assert AccessToken.decode(token)
    travel 2.seconds
    assert_nil AccessToken.decode(token)
    assert_nil AccessToken.authenticate(token)
  end

  test "rejects a token issued in the future" do
    assert_nil AccessToken.decode(sign(valid_payload(iat: 1.minute.from_now.to_i)))
  end

  test "rejects a tampered payload" do
    header, _payload, signature = issue.split(".")
    forged = [ header, b64(valid_payload(sub: users(:bob).id.to_s)), signature ].join(".")

    assert_nil AccessToken.decode(forged)
  end

  test "rejects a tampered signature" do
    token = issue
    flipped = token[-1] == "A" ? "B" : "A"
    assert_nil AccessToken.decode(token[0...-1] + flipped)
    assert_nil AccessToken.decode(token.split(".").first(2).join(".") + ".")
  end

  test "rejects a token signed with a different secret" do
    assert_nil AccessToken.decode(sign(valid_payload, key: SecureRandom.bytes(64)))
  end

  test "rejects alg none, with or without a signature" do
    unsigned = "#{b64({ alg: "none", typ: "JWT" })}.#{b64(valid_payload)}"
    [ unsigned, "#{unsigned}.", "#{unsigned}.#{issue.split(".").last}" ].each do |token|
      assert_nil AccessToken.decode(token), token
    end
    %w[None NONE nOnE].each do |alg|
      assert_nil AccessToken.decode("#{b64({ alg: alg })}.#{b64(valid_payload)}.")
    end
  end

  test "rejects RS256 tokens" do
    rsa = OpenSSL::PKey::RSA.generate(2048)
    assert_nil AccessToken.decode(sign(valid_payload, key: rsa, algorithm: "RS256"))
  end

  test "rejects HS256 forged with the RSA public key as the HMAC secret (algorithm confusion)" do
    rsa = OpenSSL::PKey::RSA.generate(2048)
    assert_nil AccessToken.decode(sign(valid_payload, key: rsa.public_key.to_pem, algorithm: "HS256"))
  end

  test "rejects other HMAC algorithms even with the right secret" do
    %w[HS384 HS512].each do |algorithm|
      assert_nil AccessToken.decode(sign(valid_payload, algorithm: algorithm)), algorithm
    end
  end

  test "rejects the wrong audience or issuer" do
    assert_nil AccessToken.decode(sign(valid_payload(aud: "someone-else")))
    assert_nil AccessToken.decode(sign(valid_payload(aud: [ "someone-else" ])))
    assert_nil AccessToken.decode(sign(valid_payload(iss: "someone-else")))
  end

  test "rejects a token missing any required claim" do
    AccessToken::REQUIRED_CLAIMS.each do |claim|
      assert_nil AccessToken.decode(sign(valid_payload.except(claim.to_sym))), "without #{claim}"
    end
  end

  test "rejects correctly signed claims of the wrong type" do
    [ { sub: @alice.id }, { sub: "0" }, { sub: "1 OR 1=1" }, { ver: "0" }, { ver: -1 }, { ver: 1.5 },
      { sid: "not-a-uuid" }, { sid: 42 }, { exp: "tomorrow" }, { iat: "now" } ].each do |override|
      assert_nil AccessToken.decode(sign_raw(valid_payload(**override))), override.inspect
    end
  end

  test "rejects garbage" do
    [ nil, "", " ", "abc", "a.b.c", "a.b", "...", 42, [ issue ], "Bearer #{issue}" ].each do |token|
      assert_nil AccessToken.decode(token), token.inspect
    end
  end

  test "refuses to sign or verify with a missing or short secret" do
    original = @config.access_token_secret
    [ nil, "", "x" * 31 ].each do |secret|
      @config.access_token_secret = secret
      assert_raises(RuntimeError) { issue }
      assert_raises(RuntimeError) { AccessToken.decode("a.b.c") }
    end
  ensure
    @config.access_token_secret = original
  end

  # --- authenticate ------------------------------------------------------------

  test "authenticate returns the user for a valid token in an active session" do
    assert_equal @alice, AccessToken.authenticate(issue)
  end

  test "authenticate still works after the session's refresh token was rotated" do
    token = issue
    assert RefreshToken.rotate(@session.token)
    assert_equal @alice, AccessToken.authenticate(token)
  end

  test "authenticate rejects a token whose version is stale" do
    token = issue
    @alice.increment!(:token_version)
    assert AccessToken.decode(token), "the signature alone is still valid"
    assert_nil AccessToken.authenticate(token)
    assert_equal @alice, AccessToken.authenticate(issue(@alice.reload))
  end

  test "authenticate rejects every token after revoke_all_sessions!" do
    other_session = RefreshToken.issue!(@alice)
    tokens = [ issue, issue(session: other_session) ]
    @alice.revoke_all_sessions!
    tokens.each { |token| assert_nil AccessToken.authenticate(token) }
  end

  test "authenticate rejects a token of a revoked session but not of the user's other sessions" do
    other_session = RefreshToken.issue!(@alice)
    token = issue
    other = issue(session: other_session)

    RefreshToken.revoke_session(@session.token)

    assert_nil AccessToken.authenticate(token)
    assert_equal @alice, AccessToken.authenticate(other)
  end

  test "authenticate rejects a token whose session has expired" do
    token = issue
    @session.update!(expires_at: 1.second.ago)
    assert_nil AccessToken.authenticate(token)
  end

  test "authenticate rejects a session id that belongs to another user" do
    bob_session = RefreshToken.issue!(users(:bob))
    assert_nil AccessToken.authenticate(issue(@alice, session: bob_session))
  end

  test "authenticate rejects a token of a deleted user" do
    token = issue
    @alice.destroy!
    assert_nil AccessToken.authenticate(token)
  end
end

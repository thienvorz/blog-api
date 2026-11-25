require "test_helper"

class ApiTokenTest < ActiveSupport::TestCase
  test "issue! returns a plaintext token once and stores only its digest" do
    api_token = ApiToken.issue!(users(:alice))

    assert api_token.token.present?
    assert_equal ApiToken.digest(api_token.token), api_token.token_digest
    assert_nil ApiToken.find(api_token.id).token
    assert_in_delta ApiToken::TTL.from_now, api_token.expires_at, 5.seconds
  end

  test "authenticate finds active tokens and rejects expired or unknown ones" do
    api_token = ApiToken.issue!(users(:alice))
    assert_equal api_token, ApiToken.authenticate(api_token.token)
    assert_nil ApiToken.authenticate("nope")
    assert_nil ApiToken.authenticate(nil)

    api_token.update!(expires_at: 1.second.ago)
    assert_nil ApiToken.authenticate(api_token.token)
  end
end

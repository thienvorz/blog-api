require "test_helper"

class Api::V1::PasswordsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @current = ApiToken.issue!(@alice)
    @other_session = ApiToken.issue!(@alice)
    @bob_session = ApiToken.issue!(users(:bob))
  end

  def change_password(params, token: @current.token)
    patch api_v1_me_password_path, params: params, headers: auth_headers(token), as: :json
  end

  test "changes the password and revokes all of the user's other tokens" do
    change_password({ current_password: "password123", password: "new-password", password_confirmation: "new-password" })

    assert_response :ok
    assert_equal @alice.id, json["id"]
    assert @alice.reload.authenticate("new-password")
    assert_not @alice.authenticate("password123")

    assert_equal [ @current.id ], @alice.api_tokens.pluck(:id)
    assert ApiToken.exists?(@bob_session.id), "other users' tokens are untouched"

    # The token used for the change keeps working; the other session is signed out.
    get api_v1_me_path, headers: auth_headers(@current.token), as: :json
    assert_response :ok
    get api_v1_me_path, headers: auth_headers(@other_session.token), as: :json
    assert_unauthorized

    post api_v1_login_path, params: { email: "alice@example.com", password: "new-password" }, as: :json
    assert_response :ok
  end

  test "returns 422 and keeps everything when current_password is wrong or missing" do
    [ { current_password: "wrong", password: "new-password" }, { password: "new-password" } ].each do |params|
      change_password(params)

      assert_response :unprocessable_content
      assert_equal({ "errors" => { "current_password" => [ "is incorrect" ] } }, json)
    end
    assert @alice.reload.authenticate("password123")
    assert_equal 2, @alice.api_tokens.count
  end

  test "returns 422 for a blank new password" do
    change_password({ current_password: "password123", password: "" })

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "password" => [ "can't be blank" ] } }, json)
    assert_equal 2, @alice.api_tokens.count
  end

  test "returns 422 for a too-short password or a confirmation mismatch, without revoking tokens" do
    change_password({ current_password: "password123", password: "short", password_confirmation: "other" })

    assert_response :unprocessable_content
    assert_equal [ "is too short (minimum is 8 characters)" ], json.dig("errors", "password")
    assert_equal [ "doesn't match Password" ], json.dig("errors", "password_confirmation")
    assert @alice.reload.authenticate("password123")
    assert_equal 2, @alice.api_tokens.count
  end

  test "requires authentication" do
    patch api_v1_me_password_path, params: { current_password: "password123", password: "new-password" }, as: :json
    assert_unauthorized
  end
end

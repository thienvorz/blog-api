require "test_helper"

# Unverified users (users.email_verified_at null) can log in and read, but
# can't create articles or comments (ApplicationController#require_verified_email!).
class Api::V1::EmailVerificationRequiredTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:unverified)
    @headers = auth_headers(@user)
  end

  def assert_verification_required
    assert_response :forbidden
    assert_equal({ "errors" => { "email_verification" => [ ApplicationController::UNVERIFIED_EMAIL_MESSAGE ] } }, json)
  end

  def article_params = { article: { title: "Unverified post", body: "Long enough body", status: "public" } }
  def comment_params(**extra) = { comment: { body: "Unverified comment", status: "public", **extra } }

  test "an unverified user can't create an article" do
    assert_no_difference "Article.count" do
      post api_v1_articles_path, params: article_params, headers: @headers, as: :json
    end

    assert_verification_required
  end

  test "an unverified user can't comment or reply" do
    article = articles(:alice_public)
    parent = article.comments.create!(body: "Top level", status: "public", user: users(:bob))

    assert_no_difference "Comment.count" do
      post api_v1_article_comments_path(article), params: comment_params, headers: @headers, as: :json
      assert_verification_required

      post api_v1_article_comments_path(article), params: comment_params(parent_id: parent.id), headers: @headers, as: :json
      assert_verification_required
    end
  end

  test "an article the unverified user can't see is still a 404" do
    post api_v1_article_comments_path(articles(:alice_private)), params: comment_params, headers: @headers, as: :json

    assert_response :not_found
  end

  test "without a login it is still a 401, not a 403" do
    post api_v1_articles_path, params: article_params, as: :json
    assert_unauthorized

    post api_v1_article_comments_path(articles(:alice_public)), params: comment_params, as: :json
    assert_unauthorized
  end

  test "an unverified user can log in and read" do
    post api_v1_login_path, params: { email: "unverified@example.com", password: "password123" }, headers: origin_headers, as: :json
    assert_response :ok
    assert_nil json.dig("user", "email_verified_at")
    headers = auth_headers(json["access_token"])

    get api_v1_me_path, headers: headers, as: :json
    assert_response :ok

    get api_v1_articles_path, headers: headers, as: :json
    assert_response :ok

    get api_v1_article_path(articles(:alice_public)), headers: headers, as: :json
    assert_response :ok

    get api_v1_article_comments_path(articles(:alice_public)), headers: headers, as: :json
    assert_response :ok
  end

  test "an unverified user can still like, bookmark and edit their profile" do
    article = articles(:alice_public)

    post api_v1_article_like_path(article), headers: @headers, as: :json
    assert_response :ok

    post api_v1_article_bookmark_path(article), headers: @headers, as: :json
    assert_response :ok

    patch api_v1_me_path, params: { user: { username: "still_unverified" } }, headers: @headers, as: :json
    assert_response :ok
  end

  test "a user whose new email is unverified keeps editing and deleting their own content" do
    alice = users(:alice)
    alice.update!(email: "alice.new@example.com")
    headers = auth_headers(alice)
    article = articles(:alice_public)
    comment = article.comments.create!(body: "Mine", status: "public", user: alice)

    patch api_v1_article_path(article), params: { article: { title: "Edited while unverified" } }, headers: headers, as: :json
    assert_response :ok

    patch api_v1_article_comment_path(article, comment), params: { comment: { body: "Edited while unverified" } }, headers: headers, as: :json
    assert_response :ok

    delete api_v1_article_comment_path(article, comment), headers: headers, as: :json
    assert_response :no_content

    post api_v1_articles_path, params: article_params, headers: headers, as: :json
    assert_verification_required
  end

  test "after verifying, the same access token can create" do
    @user.verify_email!

    post api_v1_articles_path, params: article_params, headers: @headers, as: :json
    assert_response :created

    post api_v1_article_comments_path(articles(:alice_public)), params: comment_params, headers: @headers, as: :json
    assert_response :created
  end
end

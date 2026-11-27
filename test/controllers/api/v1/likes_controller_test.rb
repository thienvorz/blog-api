require "test_helper"

class Api::V1::LikesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
    # Already liked by bob (fixture bob_likes_alice_public).
    @article = articles(:alice_public)
  end

  # --- POST /api/v1/articles/:article_id/like ---------------------------------

  test "like requires login" do
    assert_no_difference("Like.count") { post api_v1_article_like_path(@article), as: :json }
    assert_unauthorized
  end

  test "like returns the liked state and the new count" do
    assert_difference("Like.count", 1) do
      post api_v1_article_like_path(@article), headers: auth_headers(@alice), as: :json
    end

    assert_response :ok
    assert_equal({ "liked" => true, "likes_count" => 2 }, json)
    assert Like.exists?(user: @alice, article: @article)
  end

  test "like and unlike accept id-slug and reject malformed ids" do
    assert_no_difference("Like.count") do
      post api_v1_article_like_path(article_id: "#{@article.id}abc"), headers: auth_headers(@alice), as: :json
    end
    assert_response :not_found

    post api_v1_article_like_path(article_id: "#{@article.id}-alice-public"), headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal({ "liked" => true, "likes_count" => 2 }, json)

    delete api_v1_article_like_path(article_id: "#{@article.id}-stale"), headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal({ "liked" => false, "likes_count" => 1 }, json)
  end

  test "liking someone else's private article by id-slug returns 404" do
    post api_v1_article_like_path(article_id: "#{articles(:alice_private).id}-alice-private"), headers: auth_headers(@bob), as: :json

    assert_response :not_found
  end

  test "liking twice is not an error and does not add a second like" do
    headers = auth_headers(@alice)
    post api_v1_article_like_path(@article), headers: headers, as: :json

    assert_no_difference("Like.count") do
      post api_v1_article_like_path(@article), headers: headers, as: :json
    end
    assert_response :ok
    assert_equal({ "liked" => true, "likes_count" => 2 }, json)
  end

  test "authors can like their own articles, including private ones" do
    post api_v1_article_like_path(articles(:alice_private)), headers: auth_headers(@alice), as: :json

    assert_response :ok
    assert_equal({ "liked" => true, "likes_count" => 1 }, json)
  end

  test "liking an article the user can't see is a 404" do
    %i[alice_private alice_archived].each do |name|
      assert_no_difference("Like.count") do
        post api_v1_article_like_path(articles(name)), headers: auth_headers(@bob), as: :json
      end
      assert_response :not_found
      assert_equal [ "not found" ], json.dig("errors", "article")
    end
  end

  test "liking a nonexistent article is a 404" do
    post api_v1_article_like_path(article_id: 0), headers: auth_headers(@alice), as: :json
    assert_response :not_found
  end

  # --- DELETE /api/v1/articles/:article_id/like -------------------------------

  test "unlike requires login" do
    assert_no_difference("Like.count") { delete api_v1_article_like_path(@article), as: :json }
    assert_unauthorized
  end

  test "unlike removes only the user's like" do
    Like.like!(@alice, @article)

    assert_difference("Like.count", -1) do
      delete api_v1_article_like_path(@article), headers: auth_headers(@bob), as: :json
    end

    assert_response :ok
    assert_equal({ "liked" => false, "likes_count" => 1 }, json)
    assert_not Like.exists?(user: @bob, article: @article)
    assert Like.exists?(user: @alice, article: @article)
  end

  test "unliking a non-liked article is not an error" do
    assert_no_difference("Like.count") do
      delete api_v1_article_like_path(@article), headers: auth_headers(@alice), as: :json
    end

    assert_response :ok
    assert_equal({ "liked" => false, "likes_count" => 1 }, json)
  end

  test "unliking an article the user can't see is a 404, even if they liked it before it became private" do
    Like.like!(@bob, articles(:alice_private))

    assert_no_difference("Like.count") do
      delete api_v1_article_like_path(articles(:alice_private)), headers: auth_headers(@bob), as: :json
    end
    assert_response :not_found
  end
end

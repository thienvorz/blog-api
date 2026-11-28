require "test_helper"

class Api::V1::BookmarksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
    # Already bookmarked by bob (fixture bob_bookmarks_alice_public).
    @article = articles(:alice_public)
  end

  def bookmarked_at(user, article)
    Bookmark.find_by!(user: user, article: article).created_at.as_json
  end

  # --- POST /api/v1/articles/:article_id/bookmark -----------------------------

  test "bookmark requires login" do
    assert_no_difference("Bookmark.count") { post api_v1_article_bookmark_path(@article), as: :json }
    assert_unauthorized
  end

  test "bookmark returns the bookmarked state and when it was saved" do
    assert_difference("Bookmark.count", 1) do
      post api_v1_article_bookmark_path(@article), headers: auth_headers(@alice), as: :json
    end

    assert_response :ok
    assert_equal({ "bookmarked" => true, "bookmarked_at" => bookmarked_at(@alice, @article) }, json)
  end

  test "bookmarking twice is not an error and keeps the original time" do
    original = bookmarked_at(@bob, @article)

    assert_no_difference("Bookmark.count") do
      post api_v1_article_bookmark_path(@article), headers: auth_headers(@bob), as: :json
    end
    assert_response :ok
    assert_equal({ "bookmarked" => true, "bookmarked_at" => original }, json)
  end

  test "bookmarking does not change the article's public counts" do
    assert_no_changes(-> { @article.reload.attributes.values_at("likes_count", "comments_count", "updated_at") }) do
      post api_v1_article_bookmark_path(@article), headers: auth_headers(@alice), as: :json
    end
  end

  test "bookmark and unbookmark accept id-slug and reject malformed ids" do
    [ "#{@article.id}abc", "0#{@article.id}", "abc" ].each do |param|
      assert_no_difference("Bookmark.count") do
        post api_v1_article_bookmark_path(article_id: param), headers: auth_headers(@alice), as: :json
      end
      assert_response :not_found, param
    end

    post api_v1_article_bookmark_path(article_id: "#{@article.id}-alice-public"), headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert json["bookmarked"]

    delete api_v1_article_bookmark_path(article_id: "#{@article.id}-stale"), headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal({ "bookmarked" => false, "bookmarked_at" => nil }, json)
    assert_not Bookmark.exists?(user: @alice, article: @article)
  end

  test "bookmarking an article the user can't see is a 404, also by id-slug" do
    %i[alice_private alice_archived].each do |name|
      article = articles(name)
      [ article.id, article.path_param ].each do |param|
        assert_no_difference("Bookmark.count") do
          post api_v1_article_bookmark_path(article_id: param), headers: auth_headers(@bob), as: :json
        end
        assert_response :not_found
        assert_equal [ "not found" ], json.dig("errors", "article")
      end
    end
  end

  test "authors can bookmark their own private and archived articles" do
    %i[alice_private alice_archived].each do |name|
      post api_v1_article_bookmark_path(articles(name)), headers: auth_headers(@alice), as: :json

      assert_response :ok
      assert json["bookmarked"]
      assert Bookmark.exists?(user: @alice, article: articles(name))
    end
  end

  test "bookmarking a nonexistent article is a 404" do
    post api_v1_article_bookmark_path(article_id: 0), headers: auth_headers(@alice), as: :json
    assert_response :not_found

    post api_v1_article_bookmark_path(article_id: 999_999_999), headers: auth_headers(@alice), as: :json
    assert_response :not_found
  end

  # --- DELETE /api/v1/articles/:article_id/bookmark ---------------------------

  test "unbookmark requires login" do
    assert_no_difference("Bookmark.count") { delete api_v1_article_bookmark_path(@article), as: :json }
    assert_unauthorized
  end

  test "unbookmark removes only the user's bookmark" do
    Bookmark.bookmark!(@alice, @article)

    assert_difference("Bookmark.count", -1) do
      delete api_v1_article_bookmark_path(@article), headers: auth_headers(@bob), as: :json
    end

    assert_response :ok
    assert_equal({ "bookmarked" => false, "bookmarked_at" => nil }, json)
    assert_not Bookmark.exists?(user: @bob, article: @article)
    assert Bookmark.exists?(user: @alice, article: @article)
  end

  test "unbookmarking a non-bookmarked article is not an error" do
    assert_no_difference("Bookmark.count") do
      delete api_v1_article_bookmark_path(@article), headers: auth_headers(@alice), as: :json
    end

    assert_response :ok
    assert_equal({ "bookmarked" => false, "bookmarked_at" => nil }, json)
  end

  test "unbookmarking an article that became private is a 404 and keeps the bookmark" do
    @article.update!(status: "private")

    assert_no_difference("Bookmark.count") do
      delete api_v1_article_bookmark_path(@article), headers: auth_headers(@bob), as: :json
    end
    assert_response :not_found
    assert Bookmark.exists?(user: @bob, article: @article)
  end
end

require "test_helper"

class Api::V1::MyBookmarksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob) # bookmarked and liked alice_public (fixtures)
  end

  def saved(user, **params)
    get api_v1_me_bookmarks_path, params: params, headers: auth_headers(user)
    assert_response :ok
    json["articles"]
  end

  def saved_titles(user, **params)
    saved(user, **params).map { |article| article["title"] }
  end

  def bookmark(user, name, at:)
    Bookmark.create!(user: user, article: articles(name), created_at: at)
  end

  test "requires login" do
    get api_v1_me_bookmarks_path
    assert_unauthorized
  end

  test "lists the user's saved articles as list items plus bookmarked_at" do
    item = saved(@bob).sole

    assert_equal %w[articles meta], json.keys.sort
    assert_equal %w[author bookmarked_at comments_count cover_image created_at excerpt id liked_by_me likes_count path_param slug status title updated_at user_id],
                 item.keys.sort
    assert_equal articles(:alice_public).id, item["id"]
    assert_equal bookmarks(:bob_bookmarks_alice_public).created_at.as_json, item["bookmarked_at"]
    assert_equal true, item["liked_by_me"]
    assert_equal "alice", item.dig("author", "username")
  end

  test "lists only the user's own bookmarks" do
    assert_equal [], saved(@alice)
    assert_equal 0, json.dig("meta", "total_count")
  end

  test "most recently saved first, whatever the article's age, then the newer bookmark" do
    at = 1.minute.ago
    bookmark(@alice, :alice_public, at: 2.days.ago) # the oldest article
    bookmark(@alice, :bob_public, at: 3.days.ago)   # the newest article
    first = bookmark(@alice, :alice_private, at: at)
    second = bookmark(@alice, :alice_archived, at: at)
    assert_operator second.id, :>, first.id

    assert_equal [ "Alice archived", "Alice private", "Alice public", "Bob public" ], saved_titles(@alice)
  end

  test "hides articles another author made private or archived, keeps the bookmark and shows them again once public" do
    article = articles(:alice_public)

    %w[private archived].each do |status|
      article.update!(status: status)
      assert_equal [], saved(@bob), status
      assert_equal 0, json.dig("meta", "total_count")
      assert Bookmark.exists?(user: @bob, article: article)
    end

    article.update!(status: "public")
    assert_equal [ "Alice public" ], saved_titles(@bob)
  end

  test "keeps the user's own private and archived articles" do
    bookmark(@alice, :alice_private, at: 2.hours.ago)
    bookmark(@alice, :alice_archived, at: 1.hour.ago)

    assert_equal [ "Alice archived", "Alice private" ], saved_titles(@alice)
    assert_equal %w[archived private], saved(@alice).map { |item| item["status"] }
  end

  test "is paginated" do
    bookmark(@bob, :bob_public, at: 1.minute.ago)

    assert_equal [ "Alice public" ], saved_titles(@bob, page: 2, per_page: 1)
    assert_equal({ "page" => 2, "per_page" => 1, "total_count" => 2, "total_pages" => 2 }, json["meta"])
    assert_equal [], saved(@bob, page: 3, per_page: 1)
  end

  # The custom SELECT lists the article columns itself; it must not bring
  # back the (large) generated search_vector.
  test "does not load search_vector" do
    assert_no_queries_match(/search_vector/) { saved(@bob) }
  end
end

require "test_helper"

class BookmarkTest < ActiveSupport::TestCase
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
    @article = articles(:bob_public)
  end

  test "bookmark! creates a bookmark" do
    bookmark = assert_difference("Bookmark.count", 1) { Bookmark.bookmark!(@alice, @article) }

    assert_equal [ @alice, @article ], [ bookmark.user, bookmark.article ]
    assert bookmark.persisted?
  end

  # Bookmark.bookmark! inserts first, so this is also the path of a request
  # that loses a race against an identical one: its INSERT hits the unique index.
  test "bookmark! on an already-bookmarked article returns the existing bookmark with its original time" do
    existing = bookmarks(:bob_bookmarks_alice_public)

    bookmark = assert_no_difference("Bookmark.count") { Bookmark.bookmark!(@bob, articles(:alice_public)) }

    assert_equal existing, bookmark
    assert_equal existing.created_at, bookmark.created_at
  end

  test "the unique index rejects a second bookmark of the same article by the same user" do
    assert_raises(ActiveRecord::RecordNotUnique) do
      Bookmark.create!(user: @bob, article: articles(:alice_public))
    end
  end

  # Without the savepoint, the failed INSERT would abort the surrounding
  # transaction and the lookup afterwards would fail with PG::InFailedSqlTransaction.
  test "bookmark! on an already-bookmarked article works inside a surrounding transaction" do
    Bookmark.transaction do
      assert_equal bookmarks(:bob_bookmarks_alice_public), Bookmark.bookmark!(@bob, articles(:alice_public))
      assert Bookmark.exists?(user: @bob, article: articles(:alice_public))
    end
  end

  # Bookmarks are private: no counter, so the article row is never written.
  test "bookmark! and unbookmark! never update the article" do
    assert_no_queries_match(/UPDATE "articles"/) do
      Bookmark.bookmark!(@alice, @article)
      Bookmark.bookmark!(@alice, @article)
      Bookmark.unbookmark!(@alice, @article)
    end
  end

  test "unbookmark! removes the user's bookmark in one DELETE and leaves other users' bookmarks" do
    Bookmark.bookmark!(@alice, articles(:alice_public))

    assert_difference("Bookmark.count", -1) do
      assert_queries_count(1) { Bookmark.unbookmark!(@bob, articles(:alice_public)) }
    end
    assert Bookmark.exists?(user: @alice, article: articles(:alice_public))
  end

  test "unbookmark! of a non-bookmarked article does nothing" do
    assert_no_difference("Bookmark.count") { Bookmark.unbookmark!(@alice, @article) }
  end

  test "bookmarks are kept when the article becomes private or archived" do
    article = articles(:alice_public)

    %w[private archived].each do |status|
      article.update!(status: status)
      assert Bookmark.exists?(user: @bob, article: article), "bookmark kept when #{status}"
    end
  end

  test "deleting an article deletes its bookmarks" do
    assert_difference("Bookmark.count", -1) { articles(:alice_public).destroy! }
  end

  test "deleting a user deletes the bookmarks they made and the bookmarks of their articles" do
    Bookmark.bookmark!(@bob, articles(:bob_public))
    Bookmark.bookmark!(@alice, articles(:bob_public))

    # bob's bookmarks of alice_public and bob_public, and alice's of bob_public.
    assert_difference("Bookmark.count", -3) { @bob.destroy! }
    assert_not Bookmark.exists?(user: @alice)
  end

  test "the database cascades too when Rails callbacks are skipped" do
    article = articles(:alice_public)
    article.comments.delete_all # comments.article_id does not cascade

    assert_difference("Bookmark.count", -1) { Article.where(id: article).delete_all }
  end
end

require "test_helper"

class LikeTest < ActiveSupport::TestCase
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
    @article = articles(:bob_public)
  end

  test "like! creates a like" do
    like = assert_difference("Like.count", 1) { Like.like!(@alice, @article) }

    assert_equal [ @alice, @article ], [ like.user, like.article ]
    assert like.persisted?
  end

  # Like.like! inserts first, so this is also the path of a request that loses
  # a race against an identical one: its INSERT hits the unique index.
  test "like! on an already-liked article returns the existing like" do
    existing = likes(:bob_likes_alice_public)

    like = assert_no_difference("Like.count") { Like.like!(@bob, articles(:alice_public)) }

    assert_equal existing, like
  end

  test "the unique index rejects a second like of the same article by the same user" do
    assert_raises(ActiveRecord::RecordNotUnique) do
      Like.create!(user: @bob, article: articles(:alice_public))
    end
  end

  # Without the savepoint, the failed INSERT would abort the surrounding
  # transaction and the lookup afterwards would fail with PG::InFailedSqlTransaction.
  test "like! on an already-liked article works inside a surrounding transaction" do
    Like.transaction do
      assert_equal likes(:bob_likes_alice_public), Like.like!(@bob, articles(:alice_public))
      assert Like.exists?(user: @bob, article: articles(:alice_public))
    end
  end

  test "unlike! removes the user's like and leaves other users' likes" do
    Like.like!(@alice, articles(:alice_public))

    assert_difference("Like.count", -1) { Like.unlike!(@bob, articles(:alice_public)) }
    assert Like.exists?(user: @alice, article: articles(:alice_public))
  end

  test "unlike! of a non-liked article does nothing" do
    assert_no_difference("Like.count") { Like.unlike!(@alice, @article) }
  end

  test "deleting an article deletes its likes" do
    assert_difference("Like.count", -1) { articles(:alice_public).destroy! }
  end

  test "deleting a user deletes the likes they gave" do
    Like.like!(@bob, articles(:bob_public))

    # bob's like of alice_public, and bob_public (with its like) goes with bob.
    assert_difference("Like.count", -2) { @bob.destroy! }
  end

  # --- articles.likes_count (counter_cache) ----------------------------------

  test "like! increments likes_count, and a repeat like does not" do
    Like.like!(@alice, @article)
    Like.like!(@alice, @article)

    assert_equal 1, @article.reload.likes_count
  end

  test "unlike! decrements likes_count, and unliking a non-liked article does not" do
    Like.like!(@alice, @article)
    Like.unlike!(@alice, @article)
    Like.unlike!(@alice, @article)

    assert_equal 0, @article.reload.likes_count
  end

  test "destroying the same like twice (concurrent unlikes) decrements likes_count once" do
    Like.like!(@alice, @article)
    first, second = 2.times.map { Like.find_by!(user: @alice, article: @article) }

    first.destroy!
    second.destroy!

    assert_equal 0, @article.reload.likes_count
  end

  test "deleting a user decrements likes_count on every article they liked, in one UPDATE" do
    Like.like!(@bob, articles(:alice_private))

    assert_queries_match(/UPDATE "articles" SET likes_count = likes_count - 1/, count: 1) { @bob.destroy! }

    assert_equal 0, articles(:alice_public).reload.likes_count
    assert_equal 0, articles(:alice_private).reload.likes_count
  end

  test "the database cascades too when Rails callbacks are skipped" do
    article = articles(:alice_public)
    article.comments.delete_all # comments.article_id does not cascade

    assert_difference("Like.count", -1) { Article.where(id: article).delete_all }
  end
end

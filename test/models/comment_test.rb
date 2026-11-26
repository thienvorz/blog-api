require "test_helper"

# articles.comments_count counts public comments only (see Comment).
class CommentTest < ActiveSupport::TestCase
  setup do
    @article = articles(:alice_public) # 1 public + 1 private comment
  end

  def comments_count
    @article.reload.comments_count
  end

  def add_comment(status)
    @article.comments.create!(commenter: "Eve", body: "A comment.", status: status)
  end

  test "creating a public comment increments comments_count" do
    add_comment("public")
    assert_equal 2, comments_count
  end

  test "creating a private or archived comment does not change comments_count" do
    add_comment("private")
    add_comment("archived")
    assert_equal 1, comments_count
  end

  test "destroying a public comment decrements comments_count" do
    comments(:public_on_alice).destroy!
    assert_equal 0, comments_count
  end

  test "destroying a private comment does not change comments_count" do
    comments(:private_on_alice).destroy!
    assert_equal 1, comments_count
  end

  # Two requests deleting the same comment at once: both loaded it, but only
  # the first DELETE removes a row, so only that one may decrement.
  test "destroying the same comment twice decrements comments_count once" do
    first = Comment.find(comments(:public_on_alice).id)
    second = Comment.find(comments(:public_on_alice).id)

    first.destroy!
    second.destroy!

    assert_equal 0, comments_count
  end

  test "changing status out of or into public updates comments_count" do
    comment = comments(:public_on_alice)

    comment.update!(status: "archived")
    assert_equal 0, comments_count

    comment.update!(status: "private")
    assert_equal 0, comments_count

    comment.update!(status: "public")
    assert_equal 1, comments_count
  end

  test "updating other attributes does not touch the counter" do
    assert_no_queries_match(/UPDATE "articles"/) { comments(:public_on_alice).update!(body: "Edited.") }
    assert_equal 1, comments_count
  end

  test "moving a public comment to another article moves its count" do
    comments(:public_on_alice).update!(article: articles(:bob_public))

    assert_equal 0, comments_count
    assert_equal 2, articles(:bob_public).reload.comments_count
  end

  # Neither counter is updated on a row that is about to be deleted: not once
  # per comment, nor for its likes (removed by the foreign-key cascade).
  test "destroying an article does not update its counters" do
    assert_no_queries_match(/UPDATE "articles"/) { @article.destroy! }
    assert_not Like.exists?(article_id: @article.id)
  end
end

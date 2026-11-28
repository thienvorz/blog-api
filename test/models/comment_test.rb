require "test_helper"

# articles.comments_count counts public, not deleted comments, replies
# included (see Comment).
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

  # --- Replies -----------------------------------------------------------------

  def reply_to(comment, user: users(:bob), **attrs)
    comment.article.comments.create!(user: user, body: "A reply.", parent: comment, **attrs)
  end

  test "a reply to a top-level comment has that parent and no reply_to_user" do
    top = comments(:public_on_alice)
    reply = reply_to(top)

    assert_equal top, reply.parent
    assert_nil reply.reply_to_user
    assert_equal [ reply ], top.replies.to_a
    assert_equal [ top ], @article.comments.top_level.where(id: [ top.id, reply.id ]).to_a
  end

  test "a reply to a reply joins the top-level thread and remembers whom it answered" do
    top = comments(:public_on_alice)
    bobs = reply_to(top, user: users(:bob))
    alices = reply_to(bobs, user: users(:alice))

    assert_equal top, alices.reload.parent
    assert_equal users(:bob), alices.reply_to_user
    assert_equal [ bobs, alices ], top.replies.order(:id).to_a
  end

  test "replies are counted like any public comment" do
    top = comments(:public_on_alice)
    reply_to(reply_to(top))

    assert_equal 3, comments_count
  end

  test "a reply to a non-public comment takes its status and is not counted" do
    top = comments(:private_on_alice)
    reply = reply_to(top, status: "public")
    reply_to_reply = reply_to(reply, status: "public")

    assert_equal "private", reply.status
    assert_equal "private", reply_to_reply.status
    assert_equal 1, comments_count

    archived = @article.comments.create!(commenter: "Eve", body: "Old.", status: "archived")
    assert_equal "archived", reply_to(archived).status
  end

  test "a reply to a public comment keeps its own status" do
    assert_equal "private", reply_to(comments(:public_on_alice), status: "private").status
  end

  test "a reply must be on its parent's article" do
    reply = articles(:bob_public).comments.new(user: users(:bob), body: "Hi", parent: comments(:public_on_alice))

    assert_not reply.valid?
    assert_equal [ "must be a comment on the same article" ], reply.errors[:parent]
  end

  test "a parent must be top-level, also when set on update" do
    top = comments(:public_on_alice)
    reply = reply_to(top)
    other = @article.comments.create!(commenter: "Eve", body: "Other.")

    other.parent = reply
    assert_not other.valid?
    assert_equal [ "must be a top-level comment" ], other.errors[:parent]

    top.parent = top
    assert_not top.valid?
    assert_includes top.errors[:parent], "can't be the comment itself"
  end

  test "no direct reply to a deleted comment, but replies in its thread are fine" do
    top = comments(:public_on_alice)
    earlier = reply_to(top)
    top.soft_delete!

    direct = @article.comments.new(user: users(:alice), body: "Hi", parent: top)
    assert_not direct.valid?
    assert_equal [ "has been deleted" ], direct.errors[:parent]

    in_thread = reply_to(earlier, user: users(:alice))
    assert_equal top, in_thread.parent
    assert_equal users(:bob), in_thread.reply_to_user
  end

  test "deleting the answered user keeps the reply without reply_to_user" do
    top = comments(:public_on_alice)
    alices = reply_to(reply_to(top, user: users(:bob)), user: users(:alice))

    users(:bob).destroy!

    assert_nil alices.reload.reply_to_user_id
    assert_equal top, alices.parent
  end

  test "destroying an article with threads removes them without updating its counters" do
    reply_to(reply_to(comments(:public_on_alice)))
    reply_to(comments(:private_on_alice))

    assert_no_queries_match(/UPDATE "articles"/) { @article.destroy! }
    assert_not Comment.exists?(article_id: @article.id)
  end

  # --- Soft delete -------------------------------------------------------------

  test "soft_delete! keeps the row, clears the body in the database and uncounts it" do
    comment = comments(:public_on_alice)

    assert comment.soft_delete!

    assert comment.deleted?
    assert_nil comment.body
    row = Comment.find(comment.id)
    assert row.deleted?
    assert_nil row.body
    assert_equal "Carol", row.commenter
    assert_equal 0, comments_count
    assert_equal 0, Comment.counted.where(article: @article).count
  end

  test "soft-deleting a private comment does not change comments_count" do
    comments(:private_on_alice).soft_delete!

    assert_equal 1, comments_count
  end

  # Two requests deleting the same comment at once: the row lock serializes
  # them, and the second sees it already deleted.
  test "soft-deleting the same comment twice uncounts it once" do
    first = Comment.find(comments(:public_on_alice).id)
    second = Comment.find(comments(:public_on_alice).id)

    assert first.soft_delete!
    assert_not second.soft_delete!

    assert_equal 0, comments_count
  end

  test "destroying a soft-deleted placeholder does not decrement again" do
    comment = comments(:public_on_alice)
    comment.soft_delete!

    comment.destroy!

    assert_equal 0, comments_count
  end

  test "body is required unless the comment is deleted" do
    comment = comments(:public_on_alice)

    comment.body = ""
    assert_not comment.valid?
    assert_equal [ "can't be blank" ], comment.errors[:body]

    comment.deleted_at = Time.current
    assert comment.valid?
  end

  # --- remove! ------------------------------------------------------------------

  test "remove! checks for replies in the database, not on a stale record" do
    top = Comment.find(comments(:public_on_alice).id)
    reply_to(comments(:public_on_alice))

    top.remove!

    assert top.reload.deleted?
  end

  test "remove! hard-deletes a comment without replies" do
    comments(:public_on_alice).remove!

    assert_not Comment.exists?(comments(:public_on_alice).id)
    assert_equal 0, comments_count
  end

  # Two requests each deleting one of the last two replies, run one after the
  # other: the second checks the database, not its stale record. (When they
  # run at once, the parent lock gives the same order; see Comment#remove!.)
  test "remove! of the last replies purges the placeholder, even with stale records" do
    top = comments(:public_on_alice)
    first = reply_to(top)
    second = reply_to(top)
    top.soft_delete!
    stale_first = Comment.find(first.id)
    stale_second = Comment.find(second.id)

    stale_first.remove!
    assert Comment.exists?(top.id)
    stale_second.remove!

    assert_not Comment.exists?(top.id)
    assert_equal 0, comments_count
  end

  test "remove! locks the parent and the comment" do
    reply = reply_to(comments(:public_on_alice))

    assert_queries_match(/FOR UPDATE/, count: 2) { reply.remove! }
  end

  test "remove! of an already destroyed comment raises RecordNotFound and changes nothing" do
    comment = comments(:public_on_alice)
    stale = Comment.find(comment.id)
    comment.remove!

    assert_raises(ActiveRecord::RecordNotFound) { stale.remove! }
    assert_equal 0, comments_count
  end

  # --- edit ---------------------------------------------------------------------

  test "edit sets edited_at only when the body changes" do
    comment = comments(:public_on_alice)

    assert comment.edit("Nice post!") # the same text
    assert_nil comment.reload.edited_at

    assert comment.edit("Nice post, thanks!")
    assert_not_nil comment.reload.edited_at
    assert_equal "Nice post, thanks!", comment.body
  end

  # A stale record of a comment that was soft-deleted meanwhile: the lock
  # re-reads the row, so the edit fails instead of writing text back.
  test "edit of a comment deleted meanwhile fails and leaves the placeholder empty" do
    stale = Comment.find(comments(:public_on_alice).id)
    reply_to(comments(:public_on_alice))
    comments(:public_on_alice).soft_delete!

    assert_not stale.edit("Back again.")
    assert_equal [ "A deleted comment can't be edited" ], stale.errors[:base]
    assert_nil Comment.find(stale.id).body
  end

  test "a soft delete does not set edited_at" do
    comment = comments(:public_on_alice)
    comment.soft_delete!

    assert_nil comment.reload.edited_at
  end

  # --- find_by_param! -----------------------------------------------------------

  test "find_by_param! finds a comment by its id" do
    comment = comments(:public_on_alice)

    assert_equal comment, @article.comments.find_by_param!(comment.id.to_s)
    assert_equal comment, @article.comments.find_by_param!(comment.id)
  end

  test "find_by_param! rejects a malformed id without querying" do
    id = comments(:public_on_alice).id
    [ "#{id}abc", "0#{id}", "0", "00", "abc", "", " ", "#{id}-x", "#{id}.0", " #{id}", "#{id} ", "#{id}\n", "+#{id}",
      "-#{id}", "1" * 20, nil, [ id.to_s ], { id: id } ].each do |param|
      assert_no_queries do
        error = assert_raises(ActiveRecord::RecordNotFound, param.inspect) { @article.comments.find_by_param!(param) }
        assert_equal "Comment", error.model
      end
    end
  end

  test "find_by_param! raises RecordNotFound for a well-formed id of no comment, even beyond bigint" do
    [ "999999999", "9" * 19 ].each do |param|
      assert_raises(ActiveRecord::RecordNotFound, param) { Comment.find_by_param!(param) }
    end
  end

  test "find_by_param! respects the scope it is called on" do
    assert_raises(ActiveRecord::RecordNotFound) { @article.comments.find_by_param!(comments(:on_bob).id.to_s) }
  end
end

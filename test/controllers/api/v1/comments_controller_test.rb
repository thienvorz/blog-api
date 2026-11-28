require "test_helper"

class Api::V1::CommentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
    @article = articles(:alice_public)
  end

  COMMENT_KEYS = %w[article_id author body commenter created_at deleted edited_at id parent_id reply_to status updated_at].freeze
  THREAD_KEYS = (COMMENT_KEYS + %w[replies]).sort.freeze

  def comment_ids
    json["comments"].map { |comment| comment["id"] }
  end

  def reply_ids(thread_index = 0)
    json.dig("comments", thread_index, "replies").map { |reply| reply["id"] }
  end

  # Fixture comments share one created_at, so their order is their id order.
  def replies_by_thread
    json["comments"].to_h { |thread| [ thread["id"], thread["replies"].map { |reply| reply["id"] } ] }
  end

  def reply_to(comment, user: @bob, **attrs)
    comment.article.comments.create!(user: user, body: "A reply.", parent: comment, **attrs)
  end

  def post_comment(attrs, user: @bob, article: @article)
    post api_v1_article_comments_path(article), params: { comment: attrs }, headers: auth_headers(user), as: :json
  end

  # --- GET /api/v1/articles/:article_id/comments -----------------------------

  test "index shows only public comments to non-authors" do
    get api_v1_article_comments_path(@article), as: :json
    assert_response :ok
    assert_equal [ comments(:public_on_alice).id ], comment_ids
    assert_equal THREAD_KEYS, json["comments"].first.keys.sort

    get api_v1_article_comments_path(@article), headers: auth_headers(@bob), as: :json
    assert_equal [ comments(:public_on_alice).id ], comment_ids
  end

  test "the article accepts id-slug and rejects malformed ids" do
    get api_v1_article_comments_path(article_id: "#{@article.id}-alice-public"), as: :json
    assert_response :ok
    assert_equal [ comments(:public_on_alice).id ], comment_ids

    get api_v1_article_comments_path(article_id: "#{@article.id}abc"), as: :json
    assert_response :not_found
    assert_equal [ "not found" ], json.dig("errors", "article")

    assert_difference("Comment.count", 1) do
      post api_v1_article_comments_path(article_id: "#{@article.id}-stale"),
           params: { comment: { body: "Via id-slug" } }, headers: auth_headers(@bob), as: :json
    end
    assert_response :created

    comment = comments(:public_on_alice)
    assert_difference("Comment.count", -1) do
      delete api_v1_article_comment_path(article_id: "#{@article.id}-alice-public", id: comment.id), headers: auth_headers(@alice), as: :json
    end
    assert_response :no_content
  end

  test "comments of someone else's private article by id-slug return 404" do
    get api_v1_article_comments_path(article_id: "#{articles(:alice_private).id}-alice-private"), headers: auth_headers(@bob), as: :json

    assert_response :not_found
  end

  test "index includes the commenter's username and tiny avatar URL, or null author for legacy comments" do
    @alice.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")

    get api_v1_article_comments_path(articles(:bob_public)), as: :json

    author = json.dig("comments", 0, "author")
    assert_equal %w[avatar_url id username], author.keys.sort
    assert_equal "alice", author["username"]
    assert_match ACTIVE_STORAGE_VARIANT_PATH, author["avatar_url"]
    assert_equal ImageUrls.variant_path(@alice.avatar, :tiny), author["avatar_url"]

    get api_v1_article_comments_path(@article), as: :json
    assert_nil json.dig("comments", 0, "author")
  end

  test "index shows all comments to the article's author" do
    get api_v1_article_comments_path(@article), headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal [ comments(:public_on_alice).id, comments(:private_on_alice).id ].sort, comment_ids.sort
  end

  test "index returns 404 for a missing or hidden article" do
    get api_v1_article_comments_path(article_id: 0), as: :json
    assert_response :not_found

    get api_v1_article_comments_path(articles(:alice_private)), as: :json
    assert_response :not_found
  end

  # --- Replies in the index --------------------------------------------------

  test "index nests replies under their top-level comment, both oldest first" do
    top = comments(:public_on_alice)
    first = reply_to(top, user: @bob)
    second = reply_to(first, user: @alice)
    later_top = @article.comments.create!(user: @bob, body: "Later.")
    later_reply = reply_to(later_top, user: @alice)

    get api_v1_article_comments_path(@article), as: :json

    assert_response :ok
    assert_equal [ top.id, later_top.id ], comment_ids
    assert_equal [ first.id, second.id ], reply_ids(0)
    assert_equal [ later_reply.id ], reply_ids(1)

    thread = json["comments"][0]
    assert_equal THREAD_KEYS, thread.keys.sort
    assert_nil thread["parent_id"]
    assert_nil thread["reply_to"]

    direct, nested = thread["replies"]
    assert_equal COMMENT_KEYS, direct.keys.sort
    assert_equal top.id, direct["parent_id"]
    assert_nil direct["reply_to"]
    assert_equal top.id, nested["parent_id"]
    assert_equal({ "id" => @bob.id, "username" => "Bob_Builder" }, nested["reply_to"])
    assert_equal false, nested["deleted"]
    assert_nil nested["edited_at"]
  end

  test "index hides non-public replies and threads from everyone but the article's author" do
    top = comments(:public_on_alice)
    public_reply = reply_to(top)
    private_reply = reply_to(top, status: "private")
    hidden_thread_reply = reply_to(comments(:private_on_alice), status: "public")

    get api_v1_article_comments_path(@article), headers: auth_headers(@bob), as: :json
    assert_equal [ top.id ], comment_ids
    assert_equal [ public_reply.id ], reply_ids

    get api_v1_article_comments_path(@article), headers: auth_headers(@alice), as: :json
    assert_equal({ top.id => [ public_reply.id, private_reply.id ], comments(:private_on_alice).id => [ hidden_thread_reply.id ] },
                 replies_by_thread)
  end

  test "index shows a deleted comment as a placeholder while it has visible replies" do
    top = comments(:public_on_alice)
    reply = reply_to(top)
    top.soft_delete!

    get api_v1_article_comments_path(@article), as: :json

    placeholder = json["comments"].first
    assert_equal top.id, placeholder["id"]
    assert_equal true, placeholder["deleted"]
    assert_nil placeholder["body"]
    assert_equal [ reply.id ], reply_ids
  end

  test "index leaves out a deleted comment whose replies the viewer can't see" do
    top = comments(:public_on_alice)
    reply_to(top, status: "private")
    top.soft_delete!

    get api_v1_article_comments_path(@article), as: :json
    assert_equal [], comment_ids

    get api_v1_article_comments_path(@article), headers: auth_headers(@alice), as: :json
    assert_equal [ top.id, comments(:private_on_alice).id ].sort, comment_ids.sort
  end

  # --- POST /api/v1/articles/:article_id/comments ----------------------------

  test "create by a logged-in user returns 201" do
    assert_difference "@article.comments.count", 1 do
      post api_v1_article_comments_path(@article),
           params: { comment: { commenter: "Bob", body: "Great read" } },
           headers: auth_headers(@bob), as: :json
    end
    assert_response :created
    assert_equal @article.id, json["article_id"]
    assert_equal "public", json["status"]
  end

  test "create updates the article's comments_count for public comments only" do
    post api_v1_article_comments_path(@article), params: { comment: { body: "Public" } }, headers: auth_headers(@bob), as: :json
    assert_equal 2, @article.reload.comments_count

    post api_v1_article_comments_path(@article), params: { comment: { body: "Hidden", status: "private" } }, headers: auth_headers(@bob), as: :json
    assert_response :created
    assert_equal 2, @article.reload.comments_count
  end

  test "create requires authentication" do
    assert_no_difference "Comment.count" do
      post api_v1_article_comments_path(@article), params: { comment: { commenter: "Anon", body: "Hi" } }, as: :json
    end
    assert_unauthorized
  end

  test "create links the comment to the current user and defaults commenter to their username" do
    post api_v1_article_comments_path(@article),
         params: { comment: { commenter: "", body: "Great read", user_id: @alice.id } },
         headers: auth_headers(@bob), as: :json

    assert_response :created
    assert_equal @bob, Comment.find(json["id"]).user
    assert_equal "Bob_Builder", json["commenter"]
    assert_equal({ "id" => @bob.id, "username" => "Bob_Builder", "avatar_url" => nil }, json["author"])
  end

  test "create returns 422 with field errors" do
    post api_v1_article_comments_path(@article),
         params: { comment: { body: "", status: "nope" } },
         headers: auth_headers(@bob), as: :json

    assert_response :unprocessable_content
    assert_nil json.dig("errors", "commenter")
    assert_equal [ "can't be blank" ], json.dig("errors", "body")
    assert_equal [ "is not included in the list" ], json.dig("errors", "status")
  end

  test "create returns 400 when a param contains a null byte" do
    assert_no_difference "Comment.count" do
      post api_v1_article_comments_path(@article),
           params: { comment: { commenter: "Bob\u0000", body: "Hi" } },
           headers: auth_headers(@bob), as: :json
    end
    assert_response :bad_request
    assert_equal [ "contains invalid characters" ], json.dig("errors", "commenter")
  end

  test "create returns 400 when the comment param is missing" do
    post api_v1_article_comments_path(@article), params: { unrelated: "x" }, headers: auth_headers(@bob), as: :json
    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "comment")
  end

  test "create returns 404 for a missing article" do
    post api_v1_article_comments_path(article_id: 0), params: { comment: { commenter: "B", body: "Hi" } }, headers: auth_headers(@bob), as: :json
    assert_response :not_found
  end

  test "create returns a comment without replies, and a top-level one has no parent_id" do
    post_comment({ body: "Top level", parent_id: nil })

    assert_response :created
    assert_equal COMMENT_KEYS, json.keys.sort
    assert_nil json["parent_id"]
    assert_nil json["reply_to"]
    assert_equal false, json["deleted"]
    assert_nil json["edited_at"]
  end

  # --- Replies ---------------------------------------------------------------

  test "create with parent_id replies to a top-level comment and counts it" do
    top = comments(:public_on_alice)

    post_comment({ body: "I agree", parent_id: top.id })

    assert_response :created
    assert_equal COMMENT_KEYS, json.keys.sort
    assert_equal top.id, json["parent_id"]
    assert_nil json["reply_to"]
    assert_equal top, Comment.find(json["id"]).parent
    assert_equal 2, @article.reload.comments_count
  end

  test "a reply to a reply joins the thread and names whom it answered" do
    top = comments(:public_on_alice)
    bobs = reply_to(top, user: @bob)

    post_comment({ body: "@Bob_Builder thanks", parent_id: bobs.id.to_s }, user: @alice)

    assert_response :created
    assert_equal top.id, json["parent_id"]
    assert_equal({ "id" => @bob.id, "username" => "Bob_Builder" }, json["reply_to"])
  end

  test "create returns 404 for a parent that is missing, malformed, on another article or hidden" do
    on_bob = comments(:on_bob)
    [ 0, "abc", "#{comments(:public_on_alice).id}abc", "0#{comments(:public_on_alice).id}", on_bob.id,
      comments(:private_on_alice).id ].each do |parent_id|
      assert_no_difference "Comment.count" do
        post_comment({ body: "Hi", parent_id: parent_id })
      end
      assert_response :not_found, parent_id.inspect
      assert_equal [ "not found" ], json.dig("errors", "comment"), parent_id.inspect
    end
  end

  test "the article's author can reply to a private comment, and the reply stays private" do
    post_comment({ body: "Thanks", parent_id: comments(:private_on_alice).id }, user: @alice)

    assert_response :created
    assert_equal "private", json["status"]
    assert_equal 1, @article.reload.comments_count
  end

  test "create returns 422 for a direct reply to a deleted comment" do
    top = comments(:public_on_alice)
    reply_to(top)
    top.soft_delete!

    assert_no_difference "Comment.count" do
      post_comment({ body: "Hi", parent_id: top.id })
    end
    assert_response :unprocessable_content
    assert_equal [ "has been deleted" ], json.dig("errors", "parent")
  end

  # --- PATCH /api/v1/articles/:article_id/comments/:id -----------------------

  def patch_comment(comment, attrs, user: @bob, article: @article)
    patch api_v1_article_comment_path(article, comment), params: { comment: attrs }, headers: auth_headers(user), as: :json
  end

  test "update by the comment's author changes the body and sets edited_at" do
    comment = @article.comments.create!(user: @bob, body: "Frist!")

    freeze_time do
      patch_comment(comment, { body: "First!" })

      assert_response :ok
      assert_equal COMMENT_KEYS, json.keys.sort
      assert_equal "First!", json["body"]
      assert_equal Time.current.as_json, json["edited_at"]
      assert_equal Time.current, comment.reload.edited_at
    end
    assert_equal "First!", comment.body

    get api_v1_article_comments_path(@article), as: :json
    edited = json["comments"].find { |thread| thread["id"] == comment.id }
    assert_equal comment.edited_at.as_json, edited["edited_at"]
  end

  test "update with the same body doesn't set edited_at" do
    comment = @article.comments.create!(user: @bob, body: "Unchanged.")

    patch_comment(comment, { body: "Unchanged." })

    assert_response :ok
    assert_nil json["edited_at"]
    assert_nil comment.reload.edited_at
  end

  test "update changes only the body" do
    comment = @article.comments.create!(user: @bob, body: "Original.")
    other = @article.comments.create!(user: @bob, body: "Other.")

    patch_comment(comment, { body: "Edited.", status: "private", parent_id: other.id, commenter: "Someone", user_id: @alice.id })

    assert_response :ok
    comment.reload
    assert_equal [ "Edited.", "public", nil, "Bob_Builder", @bob ], [ comment.body, comment.status, comment.parent_id, comment.commenter, comment.user ]
    assert_equal 3, @article.reload.comments_count
  end

  test "a reply can be edited and stays in its thread" do
    top = comments(:public_on_alice)
    reply = reply_to(reply_to(top, user: @alice), user: @bob)

    patch_comment(reply, { body: "Edited reply." })

    assert_response :ok
    assert_equal top.id, json["parent_id"]
    assert_equal({ "id" => @alice.id, "username" => @alice.username }, json["reply_to"])
  end

  test "only the comment's author may edit it, not the article's author" do
    comment = @article.comments.create!(user: @bob, body: "Bob's.")

    patch_comment(comment, { body: "Alice was here." }, user: @alice)

    assert_response :forbidden
    assert_equal [ "Only the comment's author can edit it" ], json.dig("errors", "base")
    assert_equal "Bob's.", comment.reload.body

    # A legacy comment has no author, so nobody may edit it.
    patch_comment(comments(:public_on_alice), { body: "Mine now." }, user: @alice)
    assert_response :forbidden
  end

  test "update requires authentication" do
    comment = @article.comments.create!(user: @bob, body: "Bob's.")

    patch api_v1_article_comment_path(@article, comment), params: { comment: { body: "Anon." } }, as: :json

    assert_unauthorized
  end

  test "update returns 422 for a blank or missing body" do
    comment = @article.comments.create!(user: @bob, body: "Bob's.")

    [ { body: "" }, { body: nil }, { other: "x" } ].each do |attrs|
      patch_comment(comment, attrs)

      assert_response :unprocessable_content, attrs.inspect
      assert_equal [ "can't be blank" ], json.dig("errors", "body"), attrs.inspect
    end
    assert_equal "Bob's.", comment.reload.body
    assert_nil comment.edited_at
  end

  test "update returns 400 when the comment param is missing" do
    comment = @article.comments.create!(user: @bob, body: "Bob's.")

    # Not { body: "x" }: JSON params wrapping would turn it into comment[body].
    patch api_v1_article_comment_path(@article, comment), params: { unrelated: "x" }, headers: auth_headers(@bob), as: :json

    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "comment")
  end

  test "update returns 422 for a deleted placeholder" do
    top = @article.comments.create!(user: @bob, body: "Soon gone.")
    reply_to(top, user: @alice)
    top.soft_delete!

    patch_comment(top, { body: "Back again." })

    assert_response :unprocessable_content
    assert_equal [ "A deleted comment can't be edited" ], json.dig("errors", "base")
    assert_nil top.reload.body
  end

  test "update returns 404 for a malformed id, another article's comment or a hidden article" do
    comment = @article.comments.create!(user: @bob, body: "Bob's.")

    [ "#{comment.id}abc", "0#{comment.id}", "0", "abc" ].each do |id|
      patch_comment(id, { body: "x" })
      assert_response :not_found, id
      assert_equal [ "not found" ], json.dig("errors", "comment"), id
    end

    patch_comment(comment, { body: "x" }, article: articles(:bob_public))
    assert_response :not_found

    private_comment = articles(:alice_private).comments.create!(user: @bob, body: "On a private article.")
    patch_comment(private_comment, { body: "x" }, article: articles(:alice_private))
    assert_response :not_found
    assert_equal [ "not found" ], json.dig("errors", "article")
  end

  # --- DELETE /api/v1/articles/:article_id/comments/:id ----------------------

  test "destroy by the article's author returns 204" do
    assert_difference "Comment.count", -1 do
      delete api_v1_article_comment_path(@article, comments(:public_on_alice)), headers: auth_headers(@alice), as: :json
    end
    assert_response :no_content
    assert_empty response.body
  end

  test "destroy decrements the article's comments_count for a public comment only" do
    delete api_v1_article_comment_path(@article, comments(:private_on_alice)), headers: auth_headers(@alice), as: :json
    assert_equal 1, @article.reload.comments_count

    delete api_v1_article_comment_path(@article, comments(:public_on_alice)), headers: auth_headers(@alice), as: :json
    assert_response :no_content
    assert_equal 0, @article.reload.comments_count
  end

  test "a rejected destroy leaves comments_count alone" do
    delete api_v1_article_comment_path(@article, comments(:public_on_alice)), headers: auth_headers(@bob), as: :json
    assert_response :forbidden
    assert_equal 1, @article.reload.comments_count
  end

  test "destroy requires authentication" do
    assert_no_difference "Comment.count" do
      delete api_v1_article_comment_path(@article, comments(:public_on_alice)), as: :json
    end
    assert_unauthorized
  end

  test "destroy by neither the comment's nor the article's author returns 403" do
    assert_no_difference "Comment.count" do
      delete api_v1_article_comment_path(@article, comments(:public_on_alice)), headers: auth_headers(@bob), as: :json
    end
    assert_response :forbidden
    assert_equal [ "Only the comment's author or the article's author can delete it" ], json.dig("errors", "base")
  end

  test "the comment's author can delete it on someone else's article" do
    own = @article.comments.create!(user: @bob, body: "Mine.")

    assert_difference "Comment.count", -1 do
      delete api_v1_article_comment_path(@article, own), headers: auth_headers(@bob), as: :json
    end
    assert_response :no_content
    assert_equal 1, @article.reload.comments_count
  end

  test "the article's author can delete a comment by another user" do
    bobs = @article.comments.create!(user: @bob, body: "Bob's.")

    delete api_v1_article_comment_path(@article, bobs), headers: auth_headers(@alice), as: :json
    assert_response :no_content
    assert_not Comment.exists?(bobs.id)
  end

  test "another signed-in user's comment can't be deleted by a commenter who doesn't own the article" do
    alices = @article.comments.create!(user: @alice, body: "Alice on her own article.")

    assert_no_difference "Comment.count" do
      delete api_v1_article_comment_path(@article, alices), headers: auth_headers(@bob), as: :json
    end
    assert_response :forbidden
  end

  # --- Deleting in threads ---------------------------------------------------

  test "destroying a comment with replies leaves a placeholder and keeps the replies" do
    top = comments(:public_on_alice)
    reply = reply_to(top)

    assert_no_difference "Comment.count" do
      delete api_v1_article_comment_path(@article, top), headers: auth_headers(@alice), as: :json
    end
    assert_response :no_content

    row = top.reload
    assert row.deleted?
    assert_nil row.body
    assert_equal top, reply.reload.parent
    assert_equal 1, @article.reload.comments_count # the reply

    get api_v1_article_comments_path(@article), as: :json
    assert_equal true, json.dig("comments", 0, "deleted")
    assert_nil json.dig("comments", 0, "body")
    assert_equal [ reply.id ], reply_ids
  end

  test "destroying a placeholder again changes nothing" do
    top = comments(:public_on_alice)
    reply_to(top)
    top.soft_delete!

    assert_no_difference [ "Comment.count", "@article.reload.comments_count" ] do
      delete api_v1_article_comment_path(@article, top), headers: auth_headers(@alice), as: :json
    end
    assert_response :no_content
  end

  test "destroying a reply removes it; the last one also removes a deleted placeholder" do
    top = comments(:public_on_alice)
    first = reply_to(top)
    second = reply_to(top)
    top.soft_delete!

    assert_difference "Comment.count", -1 do
      delete api_v1_article_comment_path(@article, first), headers: auth_headers(@bob), as: :json
    end
    assert_response :no_content
    assert Comment.exists?(top.id)

    assert_difference "Comment.count", -2 do
      delete api_v1_article_comment_path(@article, second), headers: auth_headers(@bob), as: :json
    end
    assert_response :no_content
    assert_not Comment.exists?(top.id)
    assert_equal 0, @article.reload.comments_count
  end

  test "destroying the last reply keeps a top-level comment that isn't deleted" do
    top = comments(:public_on_alice)
    reply = reply_to(top)

    delete api_v1_article_comment_path(@article, reply), headers: auth_headers(@bob), as: :json

    assert_response :no_content
    assert Comment.exists?(top.id)
    assert_equal 1, @article.reload.comments_count
  end

  test "destroy returns 404 when the comment belongs to a different article" do
    assert_no_difference "Comment.count" do
      delete api_v1_article_comment_path(@article, comments(:on_bob)), headers: auth_headers(@alice), as: :json
    end
    assert_response :not_found
    assert_equal [ "not found" ], json.dig("errors", "comment")
  end

  # The integer cast used to read "7abc" and "07" as comment 7.
  test "destroy returns 404 for a malformed comment id" do
    id = comments(:public_on_alice).id

    [ "#{id}abc", "0#{id}", "0", "abc" ].each do |param|
      assert_no_difference "Comment.count" do
        delete api_v1_article_comment_path(@article, id: param), headers: auth_headers(@alice), as: :json
      end
      assert_response :not_found, param
      assert_equal [ "not found" ], json.dig("errors", "comment"), param
    end
  end
end

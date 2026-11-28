require "test_helper"

class Api::V1::CommentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
    @article = articles(:alice_public)
  end

  def comment_ids
    json["comments"].map { |comment| comment["id"] }
  end

  # --- GET /api/v1/articles/:article_id/comments -----------------------------

  test "index shows only public comments to non-authors" do
    get api_v1_article_comments_path(@article), as: :json
    assert_response :ok
    assert_equal [ comments(:public_on_alice).id ], comment_ids
    assert_equal %w[article_id author body commenter created_at id status updated_at], json["comments"].first.keys.sort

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

  test "destroy by a user who is not the article's author returns 403" do
    assert_no_difference "Comment.count" do
      delete api_v1_article_comment_path(@article, comments(:public_on_alice)), headers: auth_headers(@bob), as: :json
    end
    assert_response :forbidden
    assert_equal [ "Only the article's author can delete its comments" ], json.dig("errors", "base")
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

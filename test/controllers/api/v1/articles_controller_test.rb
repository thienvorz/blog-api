require "test_helper"

class Api::V1::ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
  end

  def ids
    json["articles"].map { |article| article["id"] }
  end

  # --- GET /api/v1/articles --------------------------------------------------

  test "index for anonymous users lists only public articles, newest first" do
    get api_v1_articles_path, as: :json

    assert_response :ok
    assert_equal "application/json", response.media_type
    assert_equal [ articles(:bob_public).id, articles(:alice_public).id ], ids
    assert_equal({ "page" => 1, "per_page" => 10, "total_count" => 2, "total_pages" => 1 }, json["meta"])
    assert_equal %w[body created_at id status title updated_at user_id], json["articles"].first.keys.sort
  end

  test "index for the author includes their private articles but never archived ones" do
    get api_v1_articles_path, headers: auth_headers(@alice), as: :json

    assert_response :ok
    assert_includes ids, articles(:alice_private).id
    assert_not_includes ids, articles(:alice_archived).id
    assert_equal 3, json.dig("meta", "total_count")
  end

  test "index does not show other users' private articles" do
    get api_v1_articles_path, headers: auth_headers(@bob), as: :json
    assert_not_includes ids, articles(:alice_private).id
  end

  test "index paginates with page and per_page" do
    get api_v1_articles_path, params: { page: 2, per_page: 1 }
    assert_response :ok
    assert_equal [ articles(:alice_public).id ], ids
    assert_equal({ "page" => 2, "per_page" => 1, "total_count" => 2, "total_pages" => 2 }, json["meta"])

    get api_v1_articles_path, params: { page: 3, per_page: 1 }
    assert_equal [], ids
  end

  test "index falls back to defaults for invalid pagination and caps per_page" do
    get api_v1_articles_path, params: { page: "abc", per_page: -5 }
    assert_equal [ 1, 10 ], json["meta"].values_at("page", "per_page")

    get api_v1_articles_path, params: { per_page: 1000 }
    assert_equal 100, json.dig("meta", "per_page")
  end

  # Without the cap, OFFSET overflows PostgreSQL's bigint and raises a 500.
  test "index caps huge page numbers and returns an empty page" do
    get api_v1_articles_path, params: { page: "99999999999999999999" }
    assert_response :ok
    assert_equal [], ids
    assert_equal Api::V1::ArticlesController::MAX_PAGE, json.dig("meta", "page")
  end

  # --- GET /api/v1/articles/:id ----------------------------------------------

  test "show returns a public article to anyone" do
    get api_v1_article_path(articles(:alice_public)), as: :json
    assert_response :ok
    assert_equal "Alice public", json["title"]
    assert_equal @alice.id, json["user_id"]
  end

  test "show returns a private article to its author" do
    get api_v1_article_path(articles(:alice_private)), headers: auth_headers(@alice), as: :json
    assert_response :ok
  end

  test "show returns 404 for a private article to anonymous users and other users" do
    get api_v1_article_path(articles(:alice_private)), as: :json
    assert_response :not_found
    assert_equal({ "errors" => { "article" => [ "not found" ] } }, json)

    get api_v1_article_path(articles(:alice_private)), headers: auth_headers(@bob), as: :json
    assert_response :not_found
  end

  test "show returns 404 for a missing article" do
    get api_v1_article_path(id: 0), as: :json
    assert_response :not_found
    assert_equal [ "not found" ], json.dig("errors", "article")
  end

  # --- POST /api/v1/articles -------------------------------------------------

  test "create requires authentication" do
    assert_no_difference "Article.count" do
      post api_v1_articles_path, params: { article: { title: "T", body: "Long enough body" } }, as: :json
    end
    assert_unauthorized
  end

  test "create makes the current user the author and defaults status to public" do
    assert_difference "@alice.articles.count", 1 do
      post api_v1_articles_path,
           params: { article: { title: "New", body: "Long enough body", user_id: @bob.id } },
           headers: auth_headers(@alice), as: :json
    end
    assert_response :created
    assert_equal @alice.id, json["user_id"]
    assert_equal "public", json["status"]
    assert_equal api_v1_article_url(json["id"]), response.headers["Location"]
  end

  test "create returns 422 with field errors" do
    post api_v1_articles_path,
         params: { article: { title: "", body: "short", status: "bogus" } },
         headers: auth_headers(@alice), as: :json

    assert_response :unprocessable_content
    assert_equal [ "can't be blank" ], json.dig("errors", "title")
    assert_equal [ "is too short (minimum is 10 characters)" ], json.dig("errors", "body")
    assert_equal [ "is not included in the list" ], json.dig("errors", "status")
  end

  # PostgreSQL cannot store NUL bytes; the pg driver would raise (a 500).
  test "create returns 400 when a param contains a null byte" do
    assert_no_difference "Article.count" do
      post api_v1_articles_path,
           params: { article: { title: "a\u0000b", body: "Long enough body" } },
           headers: auth_headers(@alice), as: :json
    end
    assert_response :bad_request
    assert_equal({ "errors" => { "title" => [ "contains invalid characters" ] } }, json)
  end

  # Note: top-level JSON attributes such as {"title": ...} are auto-wrapped into
  # "article" by wrap_parameters, so only a body with no article keys is missing.
  test "create returns 400 when the article param is missing" do
    post api_v1_articles_path, params: { unrelated: "x" }, headers: auth_headers(@alice), as: :json
    assert_response :bad_request
    assert_equal({ "errors" => { "article" => [ "is missing" ] } }, json)
  end

  # --- PATCH /api/v1/articles/:id --------------------------------------------

  test "update by the author succeeds" do
    patch api_v1_article_path(articles(:alice_public)),
          params: { article: { title: "Updated", status: "private" } },
          headers: auth_headers(@alice), as: :json

    assert_response :ok
    assert_equal "Updated", json["title"]
    assert_equal "private", articles(:alice_public).reload.status
  end

  test "update via PUT also works" do
    put api_v1_article_path(articles(:alice_public)), params: { article: { title: "Put" } }, headers: auth_headers(@alice), as: :json
    assert_response :ok
  end

  test "update requires authentication" do
    patch api_v1_article_path(articles(:alice_public)), params: { article: { title: "X" } }, as: :json
    assert_unauthorized
  end

  test "update by another user returns 403" do
    patch api_v1_article_path(articles(:alice_public)),
          params: { article: { title: "Hijacked" } },
          headers: auth_headers(@bob), as: :json

    assert_response :forbidden
    assert_equal [ "Only the author can modify this article" ], json.dig("errors", "base")
    assert_equal "Alice public", articles(:alice_public).reload.title
  end

  test "update of another user's private article returns 404" do
    patch api_v1_article_path(articles(:alice_private)), params: { article: { title: "X" } }, headers: auth_headers(@bob), as: :json
    assert_response :not_found
  end

  test "update returns 422 for invalid data" do
    patch api_v1_article_path(articles(:alice_public)), params: { article: { title: "" } }, headers: auth_headers(@alice), as: :json
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "title" => [ "can't be blank" ] } }, json)
  end

  test "update returns 404 for a missing article" do
    patch api_v1_article_path(id: 0), params: { article: { title: "X" } }, headers: auth_headers(@alice), as: :json
    assert_response :not_found
  end

  # --- DELETE /api/v1/articles/:id -------------------------------------------

  test "destroy by the author returns 204 and removes its comments" do
    article = articles(:alice_public)
    assert_difference -> { Article.count } => -1, -> { Comment.count } => -article.comments.count do
      delete api_v1_article_path(article), headers: auth_headers(@alice), as: :json
    end
    assert_response :no_content
    assert_empty response.body
  end

  test "destroy requires authentication" do
    assert_no_difference "Article.count" do
      delete api_v1_article_path(articles(:alice_public)), as: :json
    end
    assert_unauthorized
  end

  test "destroy by another user returns 403" do
    assert_no_difference "Article.count" do
      delete api_v1_article_path(articles(:alice_public)), headers: auth_headers(@bob), as: :json
    end
    assert_response :forbidden
  end

  test "destroy returns 404 for a missing article" do
    delete api_v1_article_path(id: 0), headers: auth_headers(@alice), as: :json
    assert_response :not_found
  end
end

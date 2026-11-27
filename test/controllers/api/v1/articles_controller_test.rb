require "test_helper"

class Api::V1::ArticlesControllerTest < ActionDispatch::IntegrationTest
  # Raw Markdown, including inline HTML, exactly as a user might type it.
  MARKDOWN_BODY = <<~MD
    # Hello *world*

    Some **bold** text with [a link](https://example.com) and <b>inline HTML</b>.

    ```js
    alert("hidden")
    ```
  MD

  setup do
    @alice = users(:alice)
    @bob = users(:bob)
  end

  def ids
    json["articles"].map { |article| article["id"] }
  end

  def article_in_list(id)
    json["articles"].find { |article| article["id"] == id }
  end

  # --- GET /api/v1/articles --------------------------------------------------

  test "index for anonymous users lists only public articles, newest first" do
    get api_v1_articles_path, as: :json

    assert_response :ok
    assert_equal "application/json", response.media_type
    assert_equal [ articles(:bob_public).id, articles(:alice_public).id ], ids
    assert_equal({ "page" => 1, "per_page" => 10, "total_count" => 2, "total_pages" => 1 }, json["meta"])
    assert_equal %w[author comments_count cover_image created_at excerpt id liked_by_me likes_count path_param slug status title updated_at user_id], json["articles"].first.keys.sort
    assert_equal({ "id" => @bob.id, "username" => "Bob_Builder", "avatar" => nil }, json["articles"].first["author"])
    assert_nil json["articles"].first["cover_image"]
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

  test "index returns a plain-text excerpt instead of the Markdown body" do
    article = @alice.articles.create!(title: "Markdown", body: MARKDOWN_BODY)

    get api_v1_articles_path, as: :json

    listed = article_in_list(article.id)
    assert_not listed.key?("body")
    assert_equal "Hello world Some bold text with a link and inline HTML.", listed["excerpt"]
  end

  test "index truncates long excerpts on a word boundary" do
    article = @alice.articles.create!(title: "Long", body: "lorem ipsum " * 1_000)

    get api_v1_articles_path, as: :json

    excerpt = article_in_list(article.id)["excerpt"]
    assert_operator excerpt.length, :<=, MarkdownExcerpt::DEFAULT_LENGTH
    assert_match(/\A(lorem ipsum )*lorem( ipsum)?…\z/, excerpt)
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

  test "show returns the full raw Markdown body, not rendered HTML or an excerpt" do
    article = @alice.articles.create!(title: "Markdown", body: MARKDOWN_BODY)

    get api_v1_article_path(article), as: :json

    assert_response :ok
    assert_equal %w[author body comments_count cover_image created_at id liked_by_me likes_count path_param slug status title updated_at user_id], json.keys.sort
    assert_equal MARKDOWN_BODY, json["body"]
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

  # --- :id as "<id>-<slug>" (Article.find_by_param!) ----------------------------

  test "show accepts the id alone, with its slug, or with a stale slug, and always returns the current slug" do
    article = articles(:alice_public)

    [ article.id.to_s, "#{article.id}-alice-public", "#{article.id}-slug-sai-hoac-cu" ].each do |param|
      get api_v1_article_path(id: param), as: :json

      assert_response :ok, param
      assert_equal article.id, json["id"], param
      assert_equal "alice-public", json["slug"], param
      assert_equal "#{article.id}-alice-public", json["path_param"], param
    end
  end

  test "create and update return the slug, which follows the title" do
    post api_v1_articles_path, params: { article: { title: "Học Rails cơ bản", body: "A brand new article." } },
         headers: auth_headers(@alice), as: :json
    assert_response :created
    id = json["id"]
    assert_equal "hoc-rails-co-ban", json["slug"]
    assert_equal "#{id}-hoc-rails-co-ban", json["path_param"]
    # Location stays on the plain id.
    assert_equal api_v1_article_url(id), response.location

    patch api_v1_article_path(id), params: { article: { title: "Đường đi của request" } }, headers: auth_headers(@alice), as: :json
    assert_equal "#{id}-duong-di-cua-request", json["path_param"]

    # The old link still finds the article, with the new slug.
    get api_v1_article_path(id: "#{id}-hoc-rails-co-ban"), as: :json
    assert_response :ok
    assert_equal "#{id}-duong-di-cua-request", json["path_param"]
  end

  test "index items include the slug and path_param" do
    get api_v1_articles_path, as: :json

    article = articles(:bob_public)
    item = article_in_list(article.id)
    assert_equal "bob-public", item["slug"]
    assert_equal "#{article.id}-bob-public", item["path_param"]
  end

  test "show returns a 404 JSON error for a param that does not start with an id" do
    id = articles(:alice_public).id

    [ "abc", "0-x", "0#{id}", "#{id}abc", "x-#{id}" ].each do |param|
      get api_v1_article_path(id: param), as: :json

      assert_response :not_found, param
      assert_equal({ "errors" => { "article" => [ "not found" ] } }, json, param)
    end
  end

  test "show returns 404 for someone else's private article by id-slug too" do
    param = "#{articles(:alice_private).id}-alice-private"

    get api_v1_article_path(id: param), as: :json
    assert_response :not_found

    get api_v1_article_path(id: param), headers: auth_headers(@bob), as: :json
    assert_response :not_found

    get api_v1_article_path(id: param), headers: auth_headers(@alice), as: :json
    assert_response :ok
  end

  test "update and destroy accept id-slug and reject malformed ids" do
    article = articles(:alice_public)

    patch api_v1_article_path(id: "#{article.id}abc"), params: { article: { title: "X" } }, headers: auth_headers(@alice), as: :json
    assert_response :not_found
    assert_equal "Alice public", article.reload.title

    patch api_v1_article_path(id: "#{article.id}-stale"), params: { article: { title: "Renamed" } }, headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal "Renamed", article.reload.title

    delete api_v1_article_path(id: "#{article.id}abc"), headers: auth_headers(@alice), as: :json
    assert_response :not_found

    delete api_v1_article_path(id: "#{article.id}-renamed"), headers: auth_headers(@alice), as: :json
    assert_response :no_content
    assert_not Article.exists?(article.id)
  end

  test "update of someone else's private article by id-slug returns 404" do
    patch api_v1_article_path(id: "#{articles(:alice_private).id}-alice-private"),
          params: { article: { title: "X" } }, headers: auth_headers(@bob), as: :json

    assert_response :not_found
  end

  # --- likes_count, comments_count, liked_by_me -------------------------------
  # Fixtures: bob likes alice_public; alice_public has 1 public and 1 private
  # comment; bob_public has 1 public comment and no likes.

  test "index includes the counters, and liked_by_me is false for guests" do
    get api_v1_articles_path, as: :json

    assert_equal({ "likes_count" => 1, "comments_count" => 1, "liked_by_me" => false },
                 article_in_list(articles(:alice_public).id).slice("likes_count", "comments_count", "liked_by_me"))
    assert_equal({ "likes_count" => 0, "comments_count" => 1, "liked_by_me" => false },
                 article_in_list(articles(:bob_public).id).slice("likes_count", "comments_count", "liked_by_me"))
  end

  test "index sets liked_by_me per article for the signed-in user" do
    get api_v1_articles_path, headers: auth_headers(@bob), as: :json
    assert_equal true, article_in_list(articles(:alice_public).id)["liked_by_me"]
    assert_equal false, article_in_list(articles(:bob_public).id)["liked_by_me"]

    # Another user's like is not "mine".
    get api_v1_articles_path, headers: auth_headers(@alice), as: :json
    assert_equal false, article_in_list(articles(:alice_public).id)["liked_by_me"]
  end

  test "comments_count counts public comments only, even for the article's author" do
    get api_v1_article_path(articles(:alice_public)), headers: auth_headers(@alice), as: :json
    assert_equal 1, json["comments_count"]
  end

  test "show includes the counters and liked_by_me" do
    get api_v1_article_path(articles(:alice_public)), as: :json
    assert_equal [ 1, 1, false ], json.values_at("likes_count", "comments_count", "liked_by_me")

    get api_v1_article_path(articles(:alice_public)), headers: auth_headers(@bob), as: :json
    assert_equal [ 1, 1, true ], json.values_at("likes_count", "comments_count", "liked_by_me")
  end

  test "counts in the article JSON follow likes and comments" do
    article = articles(:bob_public)
    post api_v1_article_like_path(article), headers: auth_headers(@alice), as: :json
    post api_v1_article_comments_path(article), params: { comment: { body: "Nice" } }, headers: auth_headers(@alice), as: :json

    get api_v1_article_path(article), headers: auth_headers(@alice), as: :json
    assert_equal [ 1, 2, true ], json.values_at("likes_count", "comments_count", "liked_by_me")

    delete api_v1_article_like_path(article), headers: auth_headers(@alice), as: :json

    get api_v1_articles_path, headers: auth_headers(@alice), as: :json
    assert_equal [ 0, 2, false ], article_in_list(article.id).values_at("likes_count", "comments_count", "liked_by_me")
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
    assert_equal [ 0, 0, false ], json.values_at("likes_count", "comments_count", "liked_by_me")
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

  test "create accepts a body at the maximum length and returns it unchanged" do
    body = "#{MARKDOWN_BODY}#{"x" * (Article::BODY_LENGTH.max - MARKDOWN_BODY.length)}"

    post api_v1_articles_path, params: { article: { title: "Long", body: body } }, headers: auth_headers(@alice), as: :json

    assert_response :created
    assert_equal body, json["body"]
    assert_equal body, Article.find(json["id"]).body
  end

  test "create rejects a body over the maximum length" do
    assert_no_difference "Article.count" do
      post api_v1_articles_path,
           params: { article: { title: "Too long", body: "x" * (Article::BODY_LENGTH.max + 1) } },
           headers: auth_headers(@alice), as: :json
    end
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "body" => [ "is too long (maximum is 50000 characters)" ] } }, json)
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

  # --- cover images (multipart/form-data) ------------------------------------

  test "create accepts a cover image and returns relative URLs for both variants" do
    post api_v1_articles_path,
         params: { article: { title: "With cover", body: "Long enough body", cover_image: upload("cover.jpg") } },
         headers: auth_headers(@alice)

    assert_response :created
    assert_equal %w[card detail], json["cover_image"].keys.sort
    assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("cover_image", "card")
    assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("cover_image", "detail")
    assert_equal "image/jpeg", Article.find(json["id"]).cover_image.content_type
  end

  test "the cover image variant URLs serve resized images" do
    post api_v1_articles_path,
         params: { article: { title: "With cover", body: "Long enough body", cover_image: upload("cover.jpg") } },
         headers: auth_headers(@alice)

    urls = json["cover_image"]

    { "card" => [ 800, 450 ], "detail" => [ 320, 180 ] }.each do |variant, size| # detail only shrinks
      get urls.fetch(variant)

      assert_response :ok
      assert_equal "image/jpeg", response.media_type
      image = Vips::Image.new_from_buffer(response.body, "")
      assert_equal size, [ image.width, image.height ]
    end
  end

  test "create rejects a cover image of the wrong type with 422 and saves nothing" do
    [ upload("image.gif"), upload("not_an_image.png", "image/png") ].each do |file|
      assert_no_difference [ "Article.count", "ActiveStorage::Blob.count" ] do
        post api_v1_articles_path,
             params: { article: { title: "T", body: "Long enough body", cover_image: file } },
             headers: auth_headers(@alice)
      end
      assert_response :unprocessable_content
      assert_equal({ "errors" => { "cover_image" => [ "must be a JPEG, PNG or WebP image" ] } }, json)
    end
  end

  test "create rejects a cover image over 5 MB with 422, alongside other field errors" do
    assert_no_difference [ "Article.count", "ActiveStorage::Blob.count" ] do
      post api_v1_articles_path,
           params: { article: { title: "", body: "Long enough body", cover_image: oversized_png_upload } },
           headers: auth_headers(@alice)
    end
    assert_response :unprocessable_content
    assert_equal({ "title" => [ "can't be blank" ], "cover_image" => [ "must be 5 MB or smaller" ] }, json["errors"])
  end

  test "create rejects a cover image that is not a file upload" do
    post api_v1_articles_path,
         params: { article: { title: "T", body: "Long enough body", cover_image: "some-signed-id" } },
         headers: auth_headers(@alice), as: :json
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "cover_image" => [ "must be a file uploaded as multipart/form-data" ] } }, json)
  end

  test "update replaces the cover image, and remove_cover_image removes it" do
    article = articles(:alice_public)
    article.cover_image.attach(io: file_fixture("cover.jpg").open, filename: "cover.jpg")

    patch api_v1_article_path(article), params: { article: { cover_image: upload("avatar.png") } }, headers: auth_headers(@alice)
    assert_response :ok
    assert_equal "avatar.png", article.reload.cover_image.filename.to_s

    patch api_v1_article_path(article), params: { article: { title: "Same image" } }, headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert article.reload.cover_image.attached?

    patch api_v1_article_path(article), params: { article: { remove_cover_image: true } }, headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_nil json["cover_image"]
    assert_not article.reload.cover_image.attached?
  end

  test "update rejects an invalid cover image and keeps the current one" do
    article = articles(:alice_public)
    article.cover_image.attach(io: file_fixture("cover.jpg").open, filename: "cover.jpg")

    patch api_v1_article_path(article), params: { article: { cover_image: upload("image.gif") } }, headers: auth_headers(@alice)

    assert_response :unprocessable_content
    assert_equal "cover.jpg", article.reload.cover_image.filename.to_s
  end

  test "another user cannot change the cover image" do
    patch api_v1_article_path(articles(:alice_public)), params: { article: { cover_image: upload("avatar.png") } }, headers: auth_headers(@bob)
    assert_response :forbidden
    assert_not articles(:alice_public).reload.cover_image.attached?
  end

  test "show includes the author with avatar URLs" do
    @alice.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")

    get api_v1_article_path(articles(:alice_public)), as: :json

    assert_equal %w[avatar id username], json["author"].keys.sort
    assert_equal "alice", json.dig("author", "username")
    assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("author", "avatar", "thumb")
    assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("author", "avatar", "tiny")
    assert_not json["author"].key?("email")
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

  test "the slug comes from the title, never from the client" do
    post api_v1_articles_path, params: { article: { title: "Học Rails", body: "A brand new article.", slug: "forged" } },
         headers: auth_headers(@alice), as: :json
    assert_response :created
    assert_equal "hoc-rails", Article.find(json["id"]).slug

    patch api_v1_article_path(articles(:alice_public)), params: { article: { title: "Đổi tên", slug: "forged" } },
          headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal "doi-ten", articles(:alice_public).reload.slug

    patch api_v1_article_path(articles(:alice_public)), params: { article: { slug: "forged" } },
          headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal "doi-ten", articles(:alice_public).reload.slug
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

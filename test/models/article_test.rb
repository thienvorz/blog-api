require "test_helper"

class ArticleTest < ActiveSupport::TestCase
  # Fixtures are inserted without callbacks, so their counter caches are
  # written by hand in articles.yml. This keeps them honest when fixtures change.
  test "fixture counter caches match the rows" do
    Article.find_each do |article|
      assert_equal Like.where(article: article).count, article.likes_count, "likes_count of #{article.title}"
      assert_equal Comment.publicly_visible.where(article: article).count, article.comments_count, "comments_count of #{article.title}"
    end
  end

  # --- strict_loading on the serialization scopes ------------------------------
  # A lazy load in a list is one query per record (N+1), so these scopes make
  # it an error in tests; production only logs it.

  test "with_serialized_associations raises on an association it did not preload" do
    article = Article.with_serialized_associations.find(articles(:alice_public).id)

    assert_raises(ActiveRecord::StrictLoadingViolationError) { article.comments.to_a }
  end

  test "strict_loading cascades to the preloaded records" do
    article = Article.with_serialized_associations.find(articles(:alice_public).id)

    assert_raises(ActiveRecord::StrictLoadingViolationError) { article.user.refresh_tokens.to_a }
  end

  # has_one_attached passes strict_loading: false to its associations, which
  # wins over the record's setting. That's why list_query_counts_test.rb, not
  # strict_loading, is what catches a missing image preload.
  test "strict_loading does not cover Active Storage attachments" do
    article = Article.preload(:user).strict_loading.find(articles(:alice_public).id)

    assert_nothing_raised { article.user.avatar_attachment }
    assert_nothing_raised { article.cover_image_attachment }
  end

  test "with_serialized_associations_joined loads everything the serializer needs in one query" do
    users(:alice).avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")
    articles(:alice_public).cover_image.attach(io: file_fixture("cover.jpg").open, filename: "cover.jpg")

    article = assert_queries_count(1) { Article.with_serialized_associations_joined.find(articles(:alice_public).id) }

    assert_no_queries { ArticleSerializer.call(article, liked_by_me: false) }
    assert_raises(ActiveRecord::StrictLoadingViolationError) { article.comments.to_a }
  end

  test "counters default to 0" do
    article = users(:alice).articles.create!(title: "New", body: "A brand new article.")

    assert_equal [ 0, 0 ], [ article.likes_count, article.comments_count ]
  end

  # --- slug --------------------------------------------------------------------

  test "fixture slugs match their titles" do
    Article.find_each do |article|
      assert_equal Slugger.call(article.title), article.slug, "slug of #{article.title}"
    end
  end

  test "a new article gets its slug from the title" do
    article = users(:alice).articles.create!(title: "Học Rails cơ bản", body: "A brand new article.")

    assert_equal "hoc-rails-co-ban", article.reload.slug
  end

  test "the slug follows the title" do
    article = articles(:alice_public)
    article.update!(title: "Đường đi của request")

    assert_equal "duong-di-cua-request", article.reload.slug
  end

  test "the slug is left alone when the title does not change" do
    article = articles(:alice_public)
    article.update_columns(slug: "hand-made")
    article.update!(body: "Only the body changes here.", status: "private")

    assert_equal "hand-made", article.reload.slug
  end

  test "a slug assigned directly is replaced by the title's" do
    article = users(:alice).articles.create!(title: "Real title", slug: "forged", body: "A brand new article.")
    assert_equal "real-title", article.slug

    article.update!(title: "Other title", slug: "forged-again")
    assert_equal "other-title", article.slug
  end

  # --- find_by_param! -----------------------------------------------------------

  test "find_by_param! finds by the leading id, whatever the slug says" do
    article = articles(:alice_public)

    [ article.id.to_s, "#{article.id}-alice-public", "#{article.id}-old-or-wrong-slug", "#{article.id}-",
      "#{article.id}-Học-Rails" ].each do |param|
      assert_equal article, Article.find_by_param!(param), param
    end
  end

  test "find_by_param! rejects a param that does not start with an id, without querying" do
    id = articles(:alice_public).id
    [ "abc", "", " ", "0", "0-x", "00", "0#{id}", "0#{id}-x", "#{id}abc", "#{id}.5", "#{id}_x", " #{id}", "+#{id}",
      "-#{id}", "#{id} ", "x-#{id}", "1" * 20, nil, [ id.to_s ], { id: id } ].each do |param|
      assert_no_queries do
        assert_raises(ActiveRecord::RecordNotFound, param.inspect) { Article.find_by_param!(param) }
      end
    end
  end

  test "find_by_param! reports the Article model, for the 404 body" do
    error = assert_raises(ActiveRecord::RecordNotFound) { Article.find_by_param!("abc") }

    assert_equal "Article", error.model
  end

  test "find_by_param! raises RecordNotFound for a well-formed id of no article, even beyond bigint" do
    [ "999999999", "999999999-x", "9" * 19 ].each do |param|
      assert_raises(ActiveRecord::RecordNotFound, param) { Article.find_by_param!(param) }
    end
  end

  test "find_by_param! respects the scope it is called on" do
    param = "#{articles(:alice_private).id}-alice-private"

    assert_raises(ActiveRecord::RecordNotFound) { Article.visible_to(users(:bob)).find_by_param!(param) }
    assert_raises(ActiveRecord::RecordNotFound) { Article.visible_to(nil).find_by_param!(param) }
    assert_equal articles(:alice_private), Article.visible_to(users(:alice)).find_by_param!(param)
  end

  test "PARAM_FORMAT is linear-time" do
    assert Regexp.linear_time?(Article::PARAM_FORMAT)
  end

  test "an invalid article still gets a slug, for its error response" do
    article = users(:alice).articles.new(title: "", body: "x")

    assert_not article.valid?
    assert_equal Slugger::DEFAULT, article.slug
  end
end

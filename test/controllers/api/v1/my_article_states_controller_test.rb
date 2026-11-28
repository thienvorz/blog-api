require "test_helper"

class Api::V1::MyArticleStatesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob) # likes and bookmarked alice_public (fixtures)
  end

  def states(user, article_ids)
    get api_v1_me_article_states_path, params: { article_ids: article_ids }, headers: auth_headers(user)
    assert_response :ok
    json
  end

  def id_list(*names)
    names.map { |name| articles(name).id }.join(",")
  end

  def ids(*names)
    names.map { |name| articles(name).id }
  end

  test "requires login" do
    get api_v1_me_article_states_path, params: { article_ids: id_list(:alice_public) }
    assert_unauthorized
  end

  test "returns the liked and the bookmarked ids among the given ones" do
    Bookmark.bookmark!(@bob, articles(:bob_public))

    assert_equal({ "liked_article_ids" => ids(:alice_public), "bookmarked_article_ids" => ids(:bob_public, :alice_public) },
                 states(@bob, id_list(:bob_public, :alice_public)))
  end

  test "returns only the user's own likes and bookmarks" do
    assert_equal({ "liked_article_ids" => [], "bookmarked_article_ids" => [] }, states(@alice, id_list(:alice_public, :bob_public)))
  end

  test "keeps the request order, drops duplicates and ignores unknown ids and blanks" do
    Like.like!(@bob, articles(:bob_public))
    Bookmark.bookmark!(@bob, articles(:bob_public))
    bob_public, alice_public = ids(:bob_public, :alice_public)

    result = states(@bob, " #{bob_public} , 999999999,,#{alice_public},#{bob_public},")
    assert_equal [ bob_public, alice_public ], result["liked_article_ids"]
    assert_equal [ bob_public, alice_public ], result["bookmarked_article_ids"]
  end

  test "ignores articles the user can no longer see, even if they liked or bookmarked them" do
    %i[alice_private alice_archived].each do |name|
      Like.like!(@bob, articles(name))
      Bookmark.bookmark!(@bob, articles(name))
    end

    assert_equal({ "liked_article_ids" => ids(:alice_public), "bookmarked_article_ids" => ids(:alice_public) },
                 states(@bob, id_list(:alice_private, :alice_archived, :alice_public)))
  end

  test "includes the user's own private and archived articles" do
    Like.like!(@alice, articles(:alice_private))
    Bookmark.bookmark!(@alice, articles(:alice_archived))

    assert_equal({ "liked_article_ids" => ids(:alice_private), "bookmarked_article_ids" => ids(:alice_archived) },
                 states(@alice, id_list(:alice_private, :alice_archived)))
  end

  test "answers both states with a single query" do
    article_ids = id_list(:alice_public, :bob_public)
    headers = auth_headers(@bob)

    # The access-token check, then one query with two EXISTS subqueries.
    assert_queries_count(2) do
      assert_queries_match(/EXISTS \(SELECT 1 FROM "likes".*EXISTS \(SELECT 1 FROM "bookmarks"/, count: 1) do
        get api_v1_me_article_states_path, params: { article_ids: article_ids }, headers: headers
      end
    end
    assert_response :ok
  end

  test "an empty list returns no ids without querying articles" do
    assert_no_queries_match(/"articles"/) do
      assert_equal({ "liked_article_ids" => [], "bookmarked_article_ids" => [] }, states(@bob, ""))
      assert_equal({ "liked_article_ids" => [], "bookmarked_article_ids" => [] }, states(@bob, " , "))
    end
  end

  # The parsing is shared with GET /me/likes (ArticleIdsParam), whose tests
  # cover every case; these check that this endpoint applies it.
  test "accepts up to 100 ids and rejects more" do
    hundred = ((1..99).map { |n| n + 1_000_000 } + ids(:alice_public)).join(",")
    assert_equal ids(:alice_public), states(@bob, hundred)["bookmarked_article_ids"]

    get api_v1_me_article_states_path, params: { article_ids: (1..101).to_a.join(",") }, headers: auth_headers(@bob)
    assert_response :bad_request
    assert_equal [ "must contain at most 100 ids" ], json.dig("errors", "article_ids")
  end

  test "rejects malformed and non-string ids with 400" do
    [ "abc", "0", "01", "-1", "12345678901234567890" ].each do |bad|
      get api_v1_me_article_states_path, params: { article_ids: bad }, headers: auth_headers(@bob)
      assert_response :bad_request, "for #{bad.inspect}"
      assert_equal [ "must be a comma-separated list of article ids" ], json.dig("errors", "article_ids")
    end

    get api_v1_me_article_states_path, params: { article_ids: ids(:alice_public) }, headers: auth_headers(@bob)
    assert_response :bad_request
  end

  test "ids beyond the bigint range match nothing instead of failing" do
    assert_equal({ "liked_article_ids" => [], "bookmarked_article_ids" => [] }, states(@bob, "9999999999999999999"))
  end

  test "a missing article_ids param is a 400" do
    get api_v1_me_article_states_path, headers: auth_headers(@bob)
    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "article_ids")
  end
end

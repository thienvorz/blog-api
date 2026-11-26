require "test_helper"

class Api::V1::MyLikesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob) # likes alice_public (fixture)
  end

  def liked_ids(user, article_ids)
    get api_v1_me_likes_path, params: { article_ids: article_ids }, headers: auth_headers(user)
    assert_response :ok
    json["liked_article_ids"]
  end

  def id_list(*names)
    names.map { |name| articles(name).id }.join(",")
  end

  test "requires login" do
    get api_v1_me_likes_path, params: { article_ids: id_list(:alice_public) }
    assert_unauthorized
  end

  test "returns the ids among the given ones that the user has liked" do
    assert_equal [ articles(:alice_public).id ], liked_ids(@bob, id_list(:bob_public, :alice_public))
    assert_equal [ "liked_article_ids" ], json.keys
  end

  test "returns only the user's own likes" do
    assert_equal [], liked_ids(@alice, id_list(:alice_public, :bob_public))
  end

  test "keeps the request order, drops duplicates and ignores unknown ids and blanks" do
    Like.like!(@bob, articles(:bob_public))
    bob_public, alice_public = articles(:bob_public).id, articles(:alice_public).id

    assert_equal [ bob_public, alice_public ], liked_ids(@bob, " #{bob_public} , 999999999,,#{alice_public},#{bob_public},")
  end

  test "ignores articles the user can no longer see, even if they liked them" do
    Like.like!(@bob, articles(:alice_private))
    Like.like!(@bob, articles(:alice_archived))

    assert_equal [ articles(:alice_public).id ], liked_ids(@bob, id_list(:alice_private, :alice_archived, :alice_public))
  end

  test "includes the user's own private and archived articles" do
    Like.like!(@alice, articles(:alice_private))
    Like.like!(@alice, articles(:alice_archived))

    assert_equal [ articles(:alice_private).id, articles(:alice_archived).id ], liked_ids(@alice, id_list(:alice_private, :alice_archived))
  end

  test "an empty list returns no ids without querying likes" do
    assert_no_queries_match(/"likes"/) do
      assert_equal [], liked_ids(@bob, "")
      assert_equal [], liked_ids(@bob, " , ")
    end
  end

  test "answers with a single likes query" do
    assert_queries_match(/"likes"/, count: 1) { liked_ids(@bob, id_list(:alice_public, :bob_public)) }
  end

  test "accepts up to 100 ids and rejects more" do
    assert_equal [ articles(:alice_public).id ], liked_ids(@bob, ((1..99).map { |n| n + 1_000_000 } + [ articles(:alice_public).id ]).join(","))

    get api_v1_me_likes_path, params: { article_ids: (1..101).to_a.join(",") }, headers: auth_headers(@bob)
    assert_response :bad_request
    assert_equal [ "must contain at most 100 ids" ], json.dig("errors", "article_ids")
  end

  test "duplicates do not count towards the limit" do
    assert_equal [ articles(:alice_public).id ], liked_ids(@bob, ([ articles(:alice_public).id ] * 150).join(","))
  end

  test "ids beyond the bigint range match nothing instead of failing" do
    assert_equal [], liked_ids(@bob, "9999999999999999999")
  end

  test "rejects malformed ids with 400" do
    [ "abc", "1;2", "-1", "0", "1.5", "01", "1 2", "12345678901234567890" ].each do |bad|
      get api_v1_me_likes_path, params: { article_ids: bad }, headers: auth_headers(@bob)
      assert_response :bad_request, "for #{bad.inspect}"
      assert_equal [ "must be a comma-separated list of article ids" ], json.dig("errors", "article_ids")
    end
  end

  test "rejects a non-string article_ids param with 400" do
    get api_v1_me_likes_path, params: { article_ids: [ articles(:alice_public).id ] }, headers: auth_headers(@bob)
    assert_response :bad_request
  end

  test "a missing article_ids param is a 400" do
    get api_v1_me_likes_path, headers: auth_headers(@bob)
    assert_response :bad_request
    assert_equal [ "is missing" ], json.dig("errors", "article_ids")
  end
end

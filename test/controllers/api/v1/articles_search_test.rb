require "test_helper"

# GET /api/v1/articles?q=... (full-text search, see Article.search).
# Fixture articles contain none of the words searched for here.
class Api::V1::ArticlesSearchTest < ActionDispatch::IntegrationTest
  LIST_ITEM_KEYS = %w[author comments_count cover_image created_at excerpt id liked_by_me likes_count path_param slug status title updated_at user_id].freeze

  setup do
    @alice = users(:alice)
    @bob = users(:bob)
  end

  def ids
    json["articles"].map { |article| article["id"] }
  end

  def search(q, user: nil, **params)
    get api_v1_articles_path, params: { q: q, **params }, headers: user ? auth_headers(user) : {}
    assert_response :ok
  end

  def article(title:, body: "Nội dung bài viết.", user: @alice, status: "public", **attrs)
    user.articles.create!(title: title, body: body, status: status, **attrs)
  end

  # --- Matching --------------------------------------------------------------

  test "matches words in the title and in the body" do
    in_title = article(title: "Học Rails căn bản")
    in_body = article(title: "Ghi chú", body: "Hôm nay mình học về Rails và PostgreSQL.")

    search("postgresql")
    assert_equal [ in_body.id ], ids

    search("rails")
    assert_equal [ in_title.id, in_body.id ].sort, ids.sort
  end

  test "is case- and accent-insensitive in both directions" do
    accented = article(title: "Học Rails ở Đà Nẵng")
    plain = article(title: "Hoc Rails o Da Nang")

    [ "hoc rails", "HOC RAILS", "Học Rails", "HỌC RAILS", "da nang", "Đà Nẵng", "đà nẵng" ].each do |q|
      search(q)
      assert_equal [ accented.id, plain.id ].sort, ids.sort, "q=#{q.inspect}"
    end
  end

  test "matches text stored in decomposed (NFD) Unicode form" do
    decomposed = article(title: "Học Rails".unicode_normalize(:nfd))

    search("học")
    assert_equal [ decomposed.id ], ids
  end

  test "matches word prefixes but not word middles" do
    rails = article(title: "Học Rails căn bản")

    [ "rai", "r", "ca", "căn", "hoc rai" ].each do |q|
      search(q)
      assert_equal [ rails.id ], ids, "q=#{q.inspect}"
    end

    search("ails")
    assert_equal [], ids
  end

  test "requires every term to match" do
    article(title: "Học Rails căn bản")

    search("rails python")
    assert_equal [], ids
    assert_equal 0, json.dig("meta", "total_count")
  end

  # --- Ranking ---------------------------------------------------------------

  test "ranks title matches above body-only matches, even newer or repetitive ones" do
    title_match = article(title: "Rails cho người mới", created_at: 2.days.ago)
    body_once = article(title: "Ghi chú", body: "Một chút về rails.", created_at: 1.hour.ago)
    body_many = article(title: "Ghi chú 2", body: "rails " * 200, created_at: 1.minute.ago)

    search("rails")
    assert_equal title_match.id, ids.first
    assert_equal [ body_many.id, body_once.id ].sort, ids.drop(1).sort
  end

  test "breaks relevance ties by newest first" do
    older = article(title: "Rails", created_at: 2.days.ago)
    newest = article(title: "Rails", created_at: 1.hour.ago)
    middle = article(title: "Rails", created_at: 1.day.ago)

    search("rails")
    assert_equal [ newest.id, middle.id, older.id ], ids
  end

  # --- Visibility ------------------------------------------------------------

  test "never returns other users' private articles" do
    public_one = article(title: "Rails công khai")
    private_one = article(title: "Rails bí mật", status: "private")

    search("rails")
    assert_equal [ public_one.id ], ids

    search("rails", user: @bob)
    assert_equal [ public_one.id ], ids

    search("rails", user: @alice)
    assert_equal [ public_one.id, private_one.id ].sort, ids.sort
  end

  test "never returns archived articles, not even to their author" do
    article(title: "Rails lưu trữ", status: "archived")
    article(title: "Rails lưu trữ", status: "archived", user: @bob)

    [ nil, @alice, @bob ].each do |user|
      search("rails", user: user)
      assert_equal [], ids
      assert_equal 0, json.dig("meta", "total_count")
    end
  end

  # --- Response shape and pagination -----------------------------------------

  test "paginates search results and includes the query in meta" do
    matches = 3.times.map { |i| article(title: "Rails #{i}", created_at: (i + 1).hours.ago) }
    article(title: "Python") # not a match, must not be counted

    search("rails", page: 2, per_page: 2)
    assert_equal [ matches.last.id ], ids
    assert_equal({ "page" => 2, "per_page" => 2, "total_count" => 3, "total_pages" => 2, "query" => "rails" }, json["meta"])

    search("rails", page: 3, per_page: 2)
    assert_equal [], ids
    assert_equal 3, json.dig("meta", "total_count")
  end

  test "returns the usual list items with a plain-text excerpt, never HTML or highlights" do
    found = article(title: "Rails", body: "# Tiêu đề\n\nHọc **rails** với <b>Markdown</b> và [link](https://example.com).")

    search("rails")
    item = json["articles"].sole
    assert_equal found.id, item["id"]
    assert_equal LIST_ITEM_KEYS, item.keys.sort
    assert_equal "Tiêu đề Học rails với Markdown và link.", item["excerpt"]
    assert_no_match(/[<>]/, response.body)
  end

  test "trims the query and collapses whitespace before searching and echoing it" do
    found = article(title: "Học Rails")

    search(" \t Học  　  rails \n")
    assert_equal [ found.id ], ids
    assert_equal "Học rails", json.dig("meta", "query")
  end

  # --- Empty, long and odd queries -------------------------------------------

  test "an empty, whitespace-only or non-string q behaves exactly like no q" do
    article(title: "Rails")
    get api_v1_articles_path, params: { per_page: 2 }
    expected = response.parsed_body

    [ "", "   ", "\t\n", "　 " ].each do |q|
      search(q, per_page: 2)
      assert_equal expected, response.parsed_body, "q=#{q.inspect}"
      assert_not json["meta"].key?("query")
    end

    [ { q: [ "rails" ] }, { q: { a: "rails" } } ].each do |params|
      get api_v1_articles_path, params: params.merge(per_page: 2)
      assert_response :ok
      assert_equal expected, response.parsed_body, "params=#{params.inspect}"
    end
  end

  test "caps the query at 100 characters" do
    found = article(title: "Học Rails")

    search("học " * 1_000)
    assert_equal [ found.id ], ids
    query = json.dig("meta", "query")
    assert_operator query.length, :<=, Article::SEARCH_QUERY_MAX_LENGTH
    assert_equal ("học " * 25).strip, query

    search("x" * 100_000)
    assert_equal [], ids
    assert_equal "x" * 100, json.dig("meta", "query")
  end

  test "tsquery operators and quotes in q are plain text, never a 500" do
    found = article(title: "Học Rails")
    queries = [
      "'", "''", "\"", "&", "|", "!", ":", "*", "(", ")", "\\", "<->", "&&||!!::",
      "rails & ruby", "rails | ruby", "rails:*", "rails:A", "a:b:c", "'rails", "rails'",
      "\"hoc rails\"", "(rails", "!(rails | hoc)", "rails <-> hoc", "rails\\", "%", "_", ";--"
    ]

    queries.each do |q|
      get api_v1_articles_path, params: { q: q }
      assert_response :ok, "q=#{q.inspect}"
      assert_equal q, json.dig("meta", "query")
    end

    # Punctuation around a word is ignored; operators match nothing on their own.
    [ "rails!", "!rails", "'rails'", "\"hoc rails\"", "(rails)", "rails:*" ].each do |q|
      search(q)
      assert_equal [ found.id ], ids, "q=#{q.inspect}"
    end
    search("!!!")
    assert_equal [], ids
    assert_equal({ "page" => 1, "per_page" => 10, "total_count" => 0, "total_pages" => 0, "query" => "!!!" }, json["meta"])
  end

  test "rejects a q containing a null byte with 400" do
    get api_v1_articles_path, params: { q: "rails\0" }
    assert_response :bad_request
  end
end

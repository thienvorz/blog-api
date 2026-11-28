require "test_helper"

# List endpoints must not have N+1 queries: the number of SQL queries for a
# page must not depend on how many records are on it. Each test serves a page
# of 2 records and then of 20 and expects the same pinned count both times.
#
# Every record gets every association the serializer reads (author, avatar,
# cover image, likes), so each preload query has rows to load and a lazy load
# anywhere would show up as extra queries on the bigger page. If you add a
# query on purpose, update the number and its breakdown.
class ListQueryCountsTest < ActionDispatch::IntegrationTest
  setup do
    # Only the records each test creates show up in lists.
    Article.update_all(status: "archived")
    @viewer = users(:alice)
    # Issues the session now, outside the counted blocks.
    @viewer_headers = auth_headers(@viewer)
  end

  # Adds 2 records, then 18 more, and after each expects the page to list them
  # all (+listed+) with +expected+ queries.
  def assert_constant_query_count(expected, add:, listed:, &request)
    total = 0
    [ 2, 18 ].each do |count|
      add.call(count)
      total += count

      assert_queries_count(expected, &request)
      assert_response :ok
      assert_equal total, listed.call, "records on the page"
    end
  end

  def create_user_with_avatar
    tag = SecureRandom.hex(4)
    User.create!(email: "n1-#{tag}@example.test", username: "n1_#{tag}", password: "password123",
                 avatar: { io: file_fixture("avatar.png").open, filename: "avatar.png" })
  end

  # Public articles with covers; by +author+, or each by a new author with an
  # avatar. The viewer likes every other one. Returns the articles.
  def create_articles(count, author: nil, title: "Article")
    count.times.map do |n|
      article = (author || create_user_with_avatar).articles.create!(
        title: "#{title} #{n}", body: "Body of the article.",
        cover_image: { io: file_fixture("cover.jpg").open, filename: "cover.jpg" }
      )
      Like.like!(@viewer, article) if n.even?
      article
    end
  end

  def listed_articles = json["articles"].size

  test "GET /articles as a guest" do
    # COUNT, articles, authors, avatar attachments, cover attachments, and the
    # blobs of both (the preloader loads them in one query).
    assert_constant_query_count(6, add: ->(n) { create_articles(n) }, listed: method(:listed_articles)) do
      get api_v1_articles_path(per_page: 100)
    end
  end

  test "GET /articles signed in" do
    # The guest's 6, plus the access-token check and liked_by_me for the page.
    assert_constant_query_count(8, add: ->(n) { create_articles(n) }, listed: method(:listed_articles)) do
      get api_v1_articles_path(per_page: 100), headers: @viewer_headers
    end
  end

  test "GET /articles?q= signed in" do
    add = ->(n) { create_articles(n, title: "Zyxquux") }
    assert_constant_query_count(8, add: add, listed: method(:listed_articles)) do
      get api_v1_articles_path(q: "zyxquux", per_page: 100), headers: @viewer_headers
    end
  end

  test "GET /users/:username signed in" do
    author = create_user_with_avatar
    # The profile user and their avatar attachment and blob, the access-token
    # check, COUNT, articles, cover attachments, cover blobs, liked_by_me.
    # The articles' author is the profile user (inverse_of): no query.
    assert_constant_query_count(9, add: ->(n) { create_articles(n, author: author) }, listed: method(:listed_articles)) do
      get api_v1_user_path(author.username, per_page: 100), headers: @viewer_headers
    end
  end

  test "GET /me/bookmarks" do
    add = ->(n) { create_articles(n).each { |article| Bookmark.bookmark!(@viewer, article) } }

    # The access-token check, COUNT, articles (bookmarked_at comes with them),
    # authors, avatar attachments, cover attachments, their blobs, liked_by_me.
    assert_constant_query_count(8, add: add, listed: method(:listed_articles)) do
      get api_v1_me_bookmarks_path(per_page: 100), headers: @viewer_headers
    end
  end

  # Not a list of records, but its cost must not grow with the number of ids.
  test "GET /me/article_states" do
    ids = []
    add = ->(n) { create_articles(n).each { |article| Bookmark.bookmark!(@viewer, article) && ids << article.id } }

    # The access-token check, then one query for both states (EXISTS subqueries).
    assert_constant_query_count(2, add: add, listed: -> { json["bookmarked_article_ids"].size }) do
      get api_v1_me_article_states_path(article_ids: ids.join(",")), headers: @viewer_headers
    end
    assert_equal ids.each_slice(2).map(&:first), json["liked_article_ids"]
  end

  test "GET /articles/:id/comments as a guest" do
    article = create_user_with_avatar.articles.create!(title: "Commented", body: "Body of the article.")
    add = ->(n) { n.times { article.comments.create!(user: create_user_with_avatar, body: "A comment.") } }

    # The article, comments, their users, avatar attachments, avatar blobs.
    # No reply_to_user query: no comment has one, so the preloader skips it.
    assert_constant_query_count(5, add: add, listed: -> { json["comments"].size }) do
      get api_v1_article_comments_path(article)
    end
  end

  test "GET /articles/:id/comments with replies as a guest" do
    article = create_user_with_avatar.articles.create!(title: "Threads", body: "Body of the article.")
    # Each thread: a top-level comment, a reply to it, and a reply to that
    # reply (which has a reply_to_user), all by different users.
    add = lambda do |n|
      n.times do
        top = article.comments.create!(user: create_user_with_avatar, body: "A comment.")
        reply = article.comments.create!(user: create_user_with_avatar, body: "A reply.", parent: top)
        article.comments.create!(user: create_user_with_avatar, body: "A reply to a reply.", parent: reply)
      end
    end
    listed = lambda do
      replies = json["comments"].map { |thread| thread["replies"] }
      assert(replies.all? { |thread_replies| thread_replies.size == 2 && thread_replies.last["reply_to"] }, "every thread has its replies")
      replies.size
    end

    # The article, all comments in one query (top-level and replies), their
    # users, avatar attachments, avatar blobs, the reply_to users.
    assert_constant_query_count(6, add: add, listed: listed) do
      get api_v1_article_comments_path(article)
    end
  end
end

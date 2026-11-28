module ArticleSerializer
  module_function

  # A single article (show, create, update): the full body, raw Markdown
  # exactly as stored. The API never renders it to HTML.
  # +liked_by_me+ is required so no caller can forget it (see Like.liked?).
  def call(article, liked_by_me:)
    attributes(article, { body: article.body }, liked_by_me: liked_by_me)
  end

  # A page of articles as seen by +viewer+ (nil for a guest). liked_by_me for
  # the whole page comes from one query (Like.liked_article_ids), never one per
  # article. Preload with Article.with_serialized_associations.
  def list(articles, viewer)
    articles = articles.to_a
    liked_ids = Like.liked_article_ids(viewer, articles.map(&:id))
    articles.map { |article| list_item(article, liked_by_me: liked_ids.include?(article.id)) }
  end

  # The viewer's saved articles (GET /me/bookmarks): list items plus
  # bookmarked_at, which the query selects alongside each article
  # (Article.selecting_bookmarked_at), so it costs no query here.
  def bookmarked_list(articles, viewer)
    articles = articles.to_a
    list(articles, viewer).zip(articles).map { |item, article| item.merge(bookmarked_at: article.bookmarked_at) }
  end

  # An article in a list: a short plain-text excerpt instead of the body, to
  # keep list responses small. Use #list to serialize a page.
  def list_item(article, liked_by_me:)
    attributes(article, { excerpt: MarkdownExcerpt.call(article.body) }, liked_by_me: liked_by_me)
  end

  def attributes(article, text, liked_by_me:)
    {
      id: article.id,
      title: article.title,
      # For the frontend's URLs (/articles/5-hoc-rails-co-ban). It follows the
      # title, so a stored link may carry an old slug: compare and redirect.
      slug: article.slug,
      path_param: article.path_param,
      **text,
      status: article.status,
      user_id: article.user_id,
      author: UserSerializer.author(article.user),
      cover_image: ImageUrls.variants(article.cover_image, :card, :detail),
      # Counter cache columns: no COUNT(*) per article. comments_count counts
      # public comments only (see Comment), even for the article's author.
      likes_count: article.likes_count,
      comments_count: article.comments_count,
      # Always false for guests.
      liked_by_me: liked_by_me,
      created_at: article.created_at,
      updated_at: article.updated_at
    }
  end
end

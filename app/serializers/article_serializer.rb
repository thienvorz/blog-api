module ArticleSerializer
  module_function

  # A single article (show, create, update): the full body, raw Markdown
  # exactly as stored. The API never renders it to HTML.
  def call(article)
    attributes(article, body: article.body)
  end

  # An article in a list (index, user profile): a short plain-text excerpt
  # instead of the body, to keep list responses small.
  # Preload with Article.with_serialized_associations when serializing many.
  def list_item(article)
    attributes(article, excerpt: MarkdownExcerpt.call(article.body))
  end

  def attributes(article, text)
    {
      id: article.id,
      title: article.title,
      **text,
      status: article.status,
      user_id: article.user_id,
      author: UserSerializer.author(article.user),
      cover_image: ImageUrls.variants(article.cover_image, :card, :detail),
      created_at: article.created_at,
      updated_at: article.updated_at
    }
  end
end

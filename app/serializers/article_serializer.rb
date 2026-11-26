module ArticleSerializer
  module_function

  # Preload with Article.with_serialized_associations when serializing many.
  def call(article)
    {
      id: article.id,
      title: article.title,
      body: article.body,
      status: article.status,
      user_id: article.user_id,
      author: UserSerializer.author(article.user),
      cover_image: ImageUrls.variants(article.cover_image, :card, :detail),
      created_at: article.created_at,
      updated_at: article.updated_at
    }
  end
end

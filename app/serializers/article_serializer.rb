module ArticleSerializer
  module_function

  def call(article)
    {
      id: article.id,
      title: article.title,
      body: article.body,
      status: article.status,
      user_id: article.user_id,
      created_at: article.created_at,
      updated_at: article.updated_at
    }
  end
end

module CommentSerializer
  module_function

  def call(comment)
    {
      id: comment.id,
      article_id: comment.article_id,
      commenter: comment.commenter,
      body: comment.body,
      status: comment.status,
      created_at: comment.created_at,
      updated_at: comment.updated_at
    }
  end
end

module CommentSerializer
  module_function

  # Preload with includes(user: { avatar_attachment: :blob }) when serializing many.
  def call(comment)
    {
      id: comment.id,
      article_id: comment.article_id,
      commenter: comment.commenter,
      author: author(comment.user),
      body: comment.body,
      status: comment.status,
      created_at: comment.created_at,
      updated_at: comment.updated_at
    }
  end

  # nil for comments posted before comments were linked to users.
  def author(user)
    return unless user

    { id: user.id, username: user.username, avatar_url: ImageUrls.variant_path(user.avatar, :tiny) }
  end
end

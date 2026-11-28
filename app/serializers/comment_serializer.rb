module CommentSerializer
  module_function

  # One comment, without replies: the create and update responses, and each
  # reply inside a thread. Preload user: { avatar_attachment: :blob } and
  # :reply_to_user when serializing many.
  def call(comment)
    {
      id: comment.id,
      article_id: comment.article_id,
      parent_id: comment.parent_id,
      commenter: comment.commenter,
      author: author(comment.user),
      # In a reply to a reply: whom it answered, for "@username".
      reply_to: reply_to(comment.reply_to_user),
      # nil for a deleted placeholder: its text is gone from the database.
      body: comment.body,
      status: comment.status,
      deleted: comment.deleted?,
      # Set only when the author edited the body. updated_at also moves on a
      # soft delete, so the "edited" label uses this.
      edited_at: comment.edited_at,
      created_at: comment.created_at,
      updated_at: comment.updated_at
    }
  end

  # A top-level comment with its replies nested (GET .../comments). Only
  # top-level comments carry `replies`; replies never do (one level).
  def thread(comment, replies)
    call(comment).merge(replies: replies.map { |reply| call(reply) })
  end

  # nil for comments posted before comments were linked to users.
  def author(user)
    return unless user

    { id: user.id, username: user.username, avatar_url: ImageUrls.variant_path(user.avatar, :tiny) }
  end

  # nil when the reply answered its top-level comment directly, or when the
  # answered user has been deleted.
  def reply_to(user)
    return unless user

    { id: user.id, username: user.username }
  end
end

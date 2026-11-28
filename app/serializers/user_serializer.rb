module UserSerializer
  module_function

  # The current user's own profile (signup, login, /me). Includes the email
  # and when it was verified (null = not yet).
  def call(user)
    { id: user.id, username: user.username, email: user.email, email_verified_at: user.email_verified_at,
      avatar: avatar(user), created_at: user.created_at }
  end

  # Public profile (/users/:username). Never includes the email.
  def profile(user)
    { id: user.id, username: user.username, avatar: avatar(user), created_at: user.created_at }
  end

  # Embedded as an article's `author`.
  def author(user)
    { id: user.id, username: user.username, avatar: avatar(user) }
  end

  # { thumb: "/rails/active_storage/...", tiny: "/rails/active_storage/..." } or nil.
  def avatar(user)
    ImageUrls.variants(user.avatar, :thumb, :tiny)
  end
end

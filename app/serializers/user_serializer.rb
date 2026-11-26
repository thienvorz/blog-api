module UserSerializer
  module_function

  # The current user's own profile (signup, login, /me). Includes the email.
  def call(user)
    { id: user.id, username: user.username, email: user.email, avatar: avatar(user), created_at: user.created_at }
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

  # Response body for signup/login: the plaintext token is only ever shown here.
  def with_token(user, api_token)
    { user: call(user), token: api_token.token, token_type: "Bearer", expires_at: api_token.expires_at }
  end
end

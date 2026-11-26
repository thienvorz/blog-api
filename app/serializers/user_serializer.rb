module UserSerializer
  module_function

  def call(user)
    { id: user.id, username: user.username, email: user.email, created_at: user.created_at }
  end

  # Response body for signup/login: the plaintext token is only ever shown here.
  def with_token(user, api_token)
    { user: call(user), token: api_token.token, token_type: "Bearer", expires_at: api_token.expires_at }
  end
end

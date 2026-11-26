# The refresh-token cookie and the responses that start or continue a session.
#
# The cookie is httpOnly (JavaScript can't read it), SameSite=Strict, Secure in
# production, and scoped to Path=/api/v1/auth, so the browser sends it only to
# the refresh and logout endpoints, never with ordinary API requests. Any
# response may set or clear it, whatever its own path.
#
# Endpoints that read or set the cookie also check the Origin header
# (#require_allowed_origin!). That's a second CSRF defence besides SameSite,
# and it stops a cross-site form from logging the victim into the attacker's
# account (login CSRF). Bearer-authenticated endpoints don't need it: browsers
# never attach the Authorization header on their own.
module RefreshTokenCookie
  extend ActiveSupport::Concern

  private
    def auth_config
      Rails.configuration.x.auth
    end

    # Requests without an Origin header are rejected too. Browsers always send
    # it on POST/DELETE; other clients (curl, Postman) must set it explicitly.
    def require_allowed_origin!
      return if auth_config.allowed_origins.include?(request.origin)

      render_errors({ base: [ "Request origin not allowed" ] }, status: :forbidden)
    end

    def refresh_cookie
      cookies[auth_config.refresh_cookie_name]
    end

    def refresh_cookie_options
      { path: auth_config.refresh_cookie_path, httponly: true, secure: auth_config.refresh_cookie_secure, same_site: :strict }
    end

    def set_refresh_cookie(refresh_token)
      cookies[auth_config.refresh_cookie_name] = refresh_cookie_options.merge(value: refresh_token.token, expires: refresh_token.expires_at)
    end

    # The attributes must match the ones used when setting it, or the browser
    # treats it as a different cookie and keeps the old one.
    def clear_refresh_cookie
      cookies.delete(auth_config.refresh_cookie_name, refresh_cookie_options)
    end

    # Login, signup and password change: a new session (refresh-token family).
    def render_new_session(user, status: :ok)
      render_session(user, RefreshToken.issue!(user), status: status)
    end

    # Sets the cookie to +refresh_token+ and renders a fresh access token for
    # its session: { access_token, expires_in, user }.
    def render_session(user, refresh_token, status: :ok)
      set_refresh_cookie(refresh_token)
      # Token responses must not be cached by the browser or a proxy (RFC 6749 §5.1).
      response.headers["Cache-Control"] = "no-store"
      render json: {
        access_token: AccessToken.encode(user, session_id: refresh_token.family_id),
        expires_in: AccessToken.ttl.to_i,
        user: UserSerializer.call(user)
      }, status: status
    end
end

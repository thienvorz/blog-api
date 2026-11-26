module Api
  module V1
    # Login, token refresh and logout. The refresh token travels only in the
    # httpOnly cookie (RefreshTokenCookie); access tokens only in JSON bodies
    # and the Authorization header.
    class SessionsController < ApplicationController
      include RefreshTokenCookie

      before_action :require_allowed_origin!, only: %i[create refresh destroy]
      before_action :authenticate_user!, only: :destroy_all

      # POST /api/v1/login
      # { "email": "...", "password": "..." }
      # -> 200 { access_token, expires_in, user } and sets the refresh cookie.
      def create
        email = params.require(:email)
        password = params.require(:password)

        # authenticate_by is timing-safe even when the email doesn't exist.
        if (user = User.authenticate_by(email: email, password: password))
          render_new_session(user)
        else
          render_errors({ base: [ "Invalid email or password" ] }, status: :unauthorized)
        end
      end

      # POST /api/v1/auth/refresh (cookie only, no body)
      # -> 200 { access_token, expires_in, user } with a rotated refresh cookie.
      # An unknown, expired or revoked token gives 401 and clears the cookie;
      # a revoked one also revokes its whole session (see RefreshToken.rotate).
      def refresh
        if (refresh_token = RefreshToken.rotate(refresh_cookie))
          render_session(refresh_token.user, refresh_token)
        else
          clear_refresh_cookie
          response.headers["WWW-Authenticate"] = %(Bearer realm="Application")
          render_errors({ base: [ "Invalid, expired or revoked refresh token: log in again" ] }, status: :unauthorized)
        end
      end

      # DELETE /api/v1/auth/logout (cookie only)
      # Revokes this session: its refresh token and, through the `sid` claim,
      # its access tokens. Always 204 and clears the cookie, even when it was
      # missing or already invalid, so logging out can't fail.
      def destroy
        RefreshToken.revoke_session(refresh_cookie)
        clear_refresh_cookie
        head :no_content
      end

      # DELETE /api/v1/auth/sessions (Bearer token)
      # "Log out everywhere": every access and refresh token of the user stops
      # working, including this one.
      def destroy_all
        current_user.revoke_all_sessions!
        clear_refresh_cookie
        head :no_content
      end
    end
  end
end

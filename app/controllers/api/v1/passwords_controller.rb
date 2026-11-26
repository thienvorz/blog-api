module Api
  module V1
    class PasswordsController < ApplicationController
      include RefreshTokenCookie

      wrap_parameters false

      before_action :authenticate_user!

      # PATCH /api/v1/me/password
      # { "current_password": "...", "password": "...", "password_confirmation": "..." }
      # -> 200 { access_token, expires_in, user } and a new refresh cookie.
      # On success every session of the user is revoked, so all existing access
      # and refresh tokens stop working at once, including the ones used for
      # this request. This device continues with the new session returned here;
      # other devices are signed out.
      def update
        user = current_user

        unless user.authenticate(params[:current_password].to_s)
          return render_errors({ current_password: [ "is incorrect" ] }, status: :unprocessable_content)
        end

        password = params[:password]
        # has_secure_password silently ignores an empty string, which would
        # "succeed" without changing anything.
        unless password.is_a?(String) && password.present?
          return render_errors({ password: [ "can't be blank" ] }, status: :unprocessable_content)
        end

        user.password = password
        user.password_confirmation = params[:password_confirmation].to_s if params.key?(:password_confirmation)

        new_session = User.transaction do
          if user.save
            user.revoke_all_sessions!
            RefreshToken.issue!(user)
          end
        end

        if new_session
          render_session(user, new_session)
        else
          render_validation_errors(user)
        end
      end
    end
  end
end

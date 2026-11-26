module Api
  module V1
    class RegistrationsController < ApplicationController
      include RefreshTokenCookie

      before_action :require_allowed_origin!

      # POST /api/v1/signup
      # { "user": { "username": "...", "email": "...", "password": "...", "password_confirmation": "..." } }
      # -> 201 { access_token, expires_in, user } and sets the refresh cookie.
      def create
        user = User.new(user_params)

        if user.save
          render_new_session(user, status: :created)
        else
          render_validation_errors(user)
        end
      end

      private
        def user_params
          params.require(:user).permit(:username, :email, :password, :password_confirmation)
        end
    end
  end
end

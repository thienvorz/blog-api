module Api
  module V1
    class RegistrationsController < ApplicationController
      # POST /api/v1/signup
      # { "user": { "username": "...", "email": "...", "password": "...", "password_confirmation": "..." } }
      def create
        user = User.new(user_params)

        if user.save
          render json: UserSerializer.with_token(user, ApiToken.issue!(user)), status: :created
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

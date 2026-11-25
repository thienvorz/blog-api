module Api
  module V1
    class SessionsController < ApplicationController
      before_action :authenticate_user!, only: :destroy

      # POST /api/v1/login
      # { "email": "...", "password": "..." }
      def create
        email = params.require(:email)
        password = params.require(:password)

        # authenticate_by is timing-safe even when the email doesn't exist.
        if (user = User.authenticate_by(email: email, password: password))
          render json: UserSerializer.with_token(user, ApiToken.issue!(user)), status: :ok
        else
          render_errors({ base: [ "Invalid email or password" ] }, status: :unauthorized)
        end
      end

      # DELETE /api/v1/logout — revokes only the token used for this request.
      def destroy
        current_api_token.destroy!
        head :no_content
      end
    end
  end
end

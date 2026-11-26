module Api
  module V1
    class PasswordsController < ApplicationController
      wrap_parameters false

      before_action :authenticate_user!

      # PATCH /api/v1/me/password
      # { "current_password": "...", "password": "...", "password_confirmation": "..." }
      # On success every other API token of the user is revoked (other devices are
      # signed out); the token used for this request keeps working.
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

        saved = User.transaction do
          user.save.tap do |ok|
            user.api_tokens.where.not(id: current_api_token.id).delete_all if ok
          end
        end

        if saved
          render json: UserSerializer.call(user)
        else
          render_validation_errors(user)
        end
      end
    end
  end
end

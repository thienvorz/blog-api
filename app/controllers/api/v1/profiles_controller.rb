module Api
  module V1
    # The signed-in user's own profile: /api/v1/me
    class ProfilesController < ApplicationController
      wrap_parameters :user, include: %i[username email remove_avatar]

      before_action :authenticate_user!

      # GET /api/v1/me
      def show
        render json: UserSerializer.call(current_user)
      end

      # PATCH/PUT /api/v1/me
      # { "user": { "username": "...", "email": "..." } } as JSON, or
      # multipart/form-data with user[avatar] (a file) and/or user[remove_avatar]=true.
      # A new email is unverified (User clears email_verified_at) and gets an
      # email with a verification link.
      def update
        if current_user.update(profile_params)
          UserMailer.email_verification(current_user).deliver_later if current_user.saved_change_to_email?
          render json: UserSerializer.call(current_user)
        else
          render_validation_errors(current_user)
        end
      end

      private
        def profile_params
          attrs = params.require(:user).permit(:username, :email, :avatar, :remove_avatar)
          attachment_params(attrs, :avatar)
        end
    end
  end
end

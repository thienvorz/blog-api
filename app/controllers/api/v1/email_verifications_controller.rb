module Api
  module V1
    # Email verification: the link in the email (User :email_verification
    # token, tied to the address) and sending that email again.
    class EmailVerificationsController < ApplicationController
      include RateLimited

      wrap_parameters false

      before_action :authenticate_user!, only: :create
      # After authenticate_user!, so the limit is per user. The IP limit is
      # only a backstop (see RateLimited about IPs).
      limit_rate to: 20, within: 15.minutes, by: -> { request.remote_ip }, name: "resend-ip", only: :create
      limit_rate to: 3, within: 1.hour, by: -> { current_user.id }, name: "resend-user", only: :create

      RESENT_MESSAGE = "We've sent a new verification link to your email address."

      # POST /api/v1/email/verify
      # { "token": "..." } -> 204. No login needed: the link may be opened in
      # another browser. A token works once and only for the address it was
      # sent to; otherwise (or expired) 422 token.
      def verify
        token = params.require(:token)
        user = User.find_by_token_for(:email_verification, token) if token.is_a?(String)
        return render_errors({ token: [ "is invalid or has expired" ] }, status: :unprocessable_content) unless user

        user.verify_email!
        head :no_content
      end

      # POST /api/v1/me/email_verification (Bearer, no body)
      # Sends the verification email again -> 202 { message }.
      # 422 email: already verified.
      def create
        if current_user.email_verified?
          return render_errors({ email: [ "is already verified" ] }, status: :unprocessable_content)
        end

        UserMailer.email_verification(current_user).deliver_later
        render json: { message: RESENT_MESSAGE }, status: :accepted
      end
    end
  end
end

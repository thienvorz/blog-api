module Api
  module V1
    # "Forgot password": an emailed link with a short-lived, single-use token
    # (User :password_reset), then a new password set with that token.
    # Neither endpoint needs a login, the cookie or an Origin header.
    class PasswordResetsController < ApplicationController
      include RateLimited

      wrap_parameters false

      # Per address, so one inbox can't be flooded, and per IP as a backstop
      # (see RateLimited about IPs). Every request counts, whether or not the
      # account exists, so a 429 reveals nothing either.
      limit_rate to: 20, within: 15.minutes, by: -> { request.remote_ip }, name: "forgot-ip", only: :create
      limit_rate to: 3, within: 1.hour, by: -> { email_rate_limit_key(params[:email]) }, name: "forgot-email", only: :create
      # Tokens are signed, so guessing is hopeless; this caps the bcrypt work.
      limit_rate to: 10, within: 15.minutes, by: -> { request.remote_ip }, name: "reset-ip", only: :update

      FORGOT_MESSAGE = "If an account exists for that email, we've sent it a link to reset the password."

      # POST /api/v1/password/forgot
      # { "email": "..." } -> 202 { message }, the same whether or not the
      # account exists (no account enumeration). Only a missing email is a 400.
      def create
        email = params.require(:email)
        user = User.find_by(email: email) if email.is_a?(String)
        # Only enqueued here (the job sends it), so both cases answer equally fast.
        UserMailer.password_reset(user).deliver_later if user

        render json: { message: FORGOT_MESSAGE }, status: :accepted
      end

      # POST /api/v1/password/reset
      # { "token": "...", "password": "...", "password_confirmation": "..." }
      # -> 204. Signs the user out everywhere (token_version and every refresh
      # token), like a password change; they log in with the new password.
      # 422 token: invalid, expired or already used; 422 password: invalid.
      def update
        token = params.require(:token)
        password = params[:password]

        result = User.transaction do
          # The row lock makes the token single-use under concurrency too: a
          # second request with the same token waits, then sees the new
          # password salt, and the token no longer matches.
          user = User.lock.find_by_token_for(:password_reset, token) if token.is_a?(String)
          next { token: [ "is invalid or has expired" ] } unless user
          # has_secure_password silently ignores an empty string, which would
          # "succeed" without changing anything.
          next { password: [ "can't be blank" ] } unless password.is_a?(String) && password.present?

          user.password = password
          user.password_confirmation = params[:password_confirmation].to_s if params.key?(:password_confirmation)
          # The link came by email, so the user just proved they own the inbox.
          user.email_verified_at ||= Time.current
          next user.errors.to_hash unless user.save

          user.revoke_all_sessions!
          nil
        end

        if result
          render_errors(result, status: :unprocessable_content)
        else
          head :no_content
        end
      end
    end
  end
end

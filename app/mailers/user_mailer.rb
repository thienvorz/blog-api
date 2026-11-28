# Account emails. Send them with deliver_later and pass only the user:
#
#   UserMailer.password_reset(user).deliver_later
#
# The token is generated here, when the job delivers the email, so it never
# appears in the job's (logged) arguments, only in the email itself.
class UserMailer < ApplicationMailer
  # Links to the frontend's /reset-password#token=..., which sends the token
  # with the new password to POST /api/v1/password/reset.
  def password_reset(user)
    @user = user
    @url = frontend_url("/reset-password", token: user.generate_token_for(:password_reset))
    @expires_in = User::PASSWORD_RESET_TOKEN_TTL.inspect

    mail(to: user.email, subject: "Reset your password")
  end

  # Links to the frontend's /verify-email#token=..., which sends the token
  # to POST /api/v1/email/verify.
  def email_verification(user)
    @user = user
    @url = frontend_url("/verify-email", token: user.generate_token_for(:email_verification))
    @expires_in = User::EMAIL_VERIFICATION_TOKEN_TTL.inspect

    mail(to: user.email, subject: "Verify your email address")
  end
end

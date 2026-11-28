# Previews at http://localhost:3000/rails/mailers/user_mailer (development).
# They use the first user in the database, so run bin/rails db:seed first.
class UserMailerPreview < ActionMailer::Preview
  def password_reset
    UserMailer.password_reset(User.first!)
  end

  def email_verification
    UserMailer.email_verification(User.first!)
  end
end

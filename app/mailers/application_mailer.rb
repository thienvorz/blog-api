class ApplicationMailer < ActionMailer::Base
  # MAIL_FROM (config/initializers/mail.rb), read per message.
  default from: -> { Rails.configuration.x.mail.from }
  layout "mailer"
end

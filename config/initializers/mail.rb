# Outgoing email (Action Mailer, delivered by Active Job with deliver_later).
# README "Email" documents the ENV variables and the delivery methods.
#
# - Development: letter_opener opens each email in the browser.
# - Test: the :test delivery method (ActionMailer::Base.deliveries).
# - Production: MAIL_DELIVERY_METHOD names the delivery method of an HTTP API
#   provider (Render's free plan blocks outgoing SMTP ports), registered by
#   the provider's gem; config/environments/production.rb sets it.
Rails.application.configure do
  mail = config.x.mail

  # Links in emails point to the frontend, not to this API, e.g.
  # "#{app_url}/reset-password?token=...". No trailing slash.
  default_app_url = Rails.env.production? ? "" : "http://localhost:5173"
  mail.app_url = ENV.fetch("APP_URL", default_app_url).strip.delete_suffix("/")

  # The sender of every email (ApplicationMailer). In production it must be
  # an address of a domain verified with the email provider.
  default_from = Rails.env.production? ? "" : "Blog <no-reply@localhost>"
  mail.from = ENV.fetch("MAIL_FROM", default_from).strip
end

# Fail fast in production instead of booting and failing on the first email.
# after_initialize, because the delivery methods registered by gems are only
# complete once Action Mailer has loaded. SECRET_KEY_BASE_DUMMY is set by build
# steps that boot without real secrets.
Rails.application.config.after_initialize do
  if Rails.env.production? && ENV["SECRET_KEY_BASE_DUMMY"].blank?
    mail = Rails.configuration.x.mail
    problems = MailSettings.problems(
      app_url: mail.app_url,
      from: mail.from,
      delivery_method: ENV["MAIL_DELIVERY_METHOD"],
      delivery_methods: ActionMailer::Base.delivery_methods.keys
    )
    raise "Email is not configured: #{problems.join("; ")}" if problems.any?
  end
end

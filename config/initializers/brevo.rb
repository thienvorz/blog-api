# Registers Brevo's HTTP API as the Action Mailer delivery method :brevo
# (lib/brevo_delivery.rb). Used when MAIL_DELIVERY_METHOD=brevo; the API key
# comes from BREVO_API_KEY (Brevo: Settings > SMTP & API > API Keys). Never
# commit the key. Production refuses to boot without it (MailSettings).
#
# to_prepare: runs at boot (before the after_initialize check in mail.rb) and
# again after each code reload in development, so the registered class is
# never a stale copy of the reloadable BrevoDelivery.
Rails.application.config.to_prepare do
  ActionMailer::Base.add_delivery_method :brevo, BrevoDelivery, api_key: ENV["BREVO_API_KEY"]
end

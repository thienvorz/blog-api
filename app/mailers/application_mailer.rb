class ApplicationMailer < ActionMailer::Base
  # MAIL_FROM (config/initializers/mail.rb), read per message.
  default from: -> { Rails.configuration.x.mail.from }
  layout "mailer"

  private
    # A link to a page of the frontend (APP_URL), never to this API:
    # frontend_url("/reset-password", token: "...") ->
    # "https://blog.example.com/reset-password?token=..."
    def frontend_url(path, **query)
      url = Rails.configuration.x.mail.app_url + path
      query.empty? ? url : "#{url}?#{URI.encode_www_form(query)}"
    end
end

class ApplicationMailer < ActionMailer::Base
  # MAIL_FROM (config/initializers/mail.rb), read per message.
  default from: -> { Rails.configuration.x.mail.from }
  layout "mailer"

  private
    # A link to a page of the frontend (APP_URL), never to this API. The
    # params go in the URL fragment, which browsers never send to a server,
    # so tokens stay out of the Worker's and Rails' request logs (and out of
    # Referer headers):
    # frontend_url("/reset-password", token: "...") ->
    # "https://blog.example.com/reset-password#token=..."
    def frontend_url(path, **fragment)
      url = Rails.configuration.x.mail.app_url + path
      fragment.empty? ? url : "#{url}##{URI.encode_www_form(fragment)}"
    end
end

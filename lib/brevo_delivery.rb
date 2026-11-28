require "net/http"

# Action Mailer delivery method for Brevo's transactional email HTTP API
# (POST https://api.brevo.com/v3/smtp/email). Render's free plan blocks
# outgoing SMTP ports; this uses HTTPS (443). Registered as :brevo by
# config/initializers/brevo.rb, selected with MAIL_DELIVERY_METHOD=brevo.
#
# Brevo has no maintained gem with an Action Mailer adapter (its Ruby SDK is
# a plain API client), and one JSON POST doesn't need one.
class BrevoDelivery
  ENDPOINT = URI("https://api.brevo.com/v3/smtp/email")
  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 15

  class Error < StandardError; end

  # Mail's delivery-method interface: new(settings), #settings, #deliver!(mail).
  attr_accessor :settings

  def initialize(settings)
    @settings = settings
  end

  # Raises BrevoDelivery::Error unless Brevo accepted the email (2xx), so a
  # failure fails the job and shows up in the log. The message never includes
  # the API key.
  def deliver!(mail)
    api_key = settings[:api_key]
    raise Error, "BREVO_API_KEY is not set" if api_key.blank?

    request = Net::HTTP::Post.new(ENDPOINT, "api-key" => api_key, "accept" => "application/json",
                                            "content-type" => "application/json")
    request.body = payload(mail).to_json
    response = send_request(request)
    raise Error, "Brevo answered #{response.code}: #{response.body.to_s.truncate(500)}" unless response.is_a?(Net::HTTPSuccess)

    response
  end

  # The JSON body: https://developers.brevo.com/reference/sendtransacemail
  def payload(mail)
    {
      sender: contacts(mail, :from).first,
      to: contacts(mail, :to),
      cc: contacts(mail, :cc).presence,
      bcc: contacts(mail, :bcc).presence,
      replyTo: contacts(mail, :reply_to).first,
      subject: mail.subject,
      htmlContent: content(mail, "text/html"),
      textContent: content(mail, "text/plain")
    }.compact
  end

  private
    # Tests override this to capture the request instead of calling Brevo.
    def send_request(request)
      Net::HTTP.start(ENDPOINT.host, ENDPOINT.port, use_ssl: true,
                      open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) { |http| http.request(request) }
    end

    # [{ email:, name: }] for an address header ("Blog <no-reply@x>" -> name "Blog").
    def contacts(mail, header)
      field = mail[header]
      return [] unless field
      # Mail keeps a value it can't parse as addresses as plain text.
      raise Error, "the #{header} header is not a valid email address (check MAIL_FROM for :from)" unless field.field.respond_to?(:addrs)

      field.addrs.map { |address| { email: address.address, name: address.display_name.presence }.compact }
    end

    # The decoded part of +mime_type+, from a multipart or a single-part email.
    def content(mail, mime_type)
      part = mail.multipart? ? mail.all_parts.find { |p| p.mime_type == mime_type && !p.attachment? } : (mail if mail.mime_type == mime_type)
      part&.decoded
    end
end

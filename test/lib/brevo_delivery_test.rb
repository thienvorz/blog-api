require "test_helper"

class BrevoDeliveryTest < ActiveSupport::TestCase
  # Captures the request instead of calling Brevo, and answers +response+.
  class FakeBrevo < BrevoDelivery
    attr_reader :requests

    def initialize(settings, response:)
      super(settings)
      @response = response
      @requests = []
    end

    private
      def send_request(request)
        @requests << request
        @response
      end
  end

  def http_response(klass, code, body = "")
    klass.new("1.1", code, "").tap do |response|
      response.instance_variable_set(:@body, body)
      response.instance_variable_set(:@read, true)
    end
  end

  def delivery(response = http_response(Net::HTTPCreated, "201", '{"messageId":"<1@smtp-relay.mailin.fr>"}'), api_key: "test-key")
    FakeBrevo.new({ api_key: api_key }, response: response)
  end

  def reset_email = UserMailer.password_reset(users(:alice)).message

  test "posts the email as JSON to Brevo's transactional email API" do
    brevo = delivery
    email = reset_email

    brevo.deliver!(email)

    request = brevo.requests.sole
    assert_equal "POST", request.method
    assert_equal "https://api.brevo.com/v3/smtp/email", request.uri.to_s
    assert_equal "test-key", request["api-key"]
    assert_equal "application/json", request["content-type"]
    assert_equal "application/json", request["accept"]

    body = JSON.parse(request.body)
    assert_equal({ "email" => "no-reply@localhost", "name" => "Blog" }, body["sender"])
    assert_equal [ { "email" => "alice@example.com" } ], body["to"]
    assert_equal "Reset your password", body["subject"]
    assert_equal email.html_part.decoded, body["htmlContent"]
    assert_equal email.text_part.decoded, body["textContent"]
    assert_match "/reset-password#token=", body["textContent"]
    assert_equal %w[htmlContent sender subject textContent to], body.keys.sort
  end

  test "includes cc, bcc and reply-to when present, and display names" do
    mail = Mail.new do
      from "Blog <no-reply@blog.example.com>"
      to "Alice <alice@example.com>, bob@example.com"
      cc "carol@example.com"
      bcc "audit@example.com"
      reply_to "Support <support@blog.example.com>"
      subject "Hi"
      content_type "text/plain; charset=UTF-8"
      body "Plain only"
    end

    body = delivery.payload(mail)

    assert_equal [ { email: "alice@example.com", name: "Alice" }, { email: "bob@example.com" } ], body[:to]
    assert_equal [ { email: "carol@example.com" } ], body[:cc]
    assert_equal [ { email: "audit@example.com" } ], body[:bcc]
    assert_equal({ email: "support@blog.example.com", name: "Support" }, body[:replyTo])
    assert_equal "Plain only", body[:textContent]
    assert_nil body[:htmlContent]
  end

  test "a non-2xx answer raises with Brevo's message, never the API key" do
    brevo = delivery(http_response(Net::HTTPBadRequest, "400", '{"code":"invalid_parameter","message":"sender is not valid"}'),
                     api_key: "secret-key-123")

    error = assert_raises(BrevoDelivery::Error) { brevo.deliver!(reset_email) }

    assert_match "Brevo answered 400", error.message
    assert_match "sender is not valid", error.message
    assert_no_match "secret-key-123", error.message
  end

  test "a 401 (wrong key) raises too" do
    brevo = delivery(http_response(Net::HTTPUnauthorized, "401", '{"code":"unauthorized","message":"Key not found"}'))

    assert_raises(BrevoDelivery::Error) { brevo.deliver!(reset_email) }
  end

  test "a From that isn't an email address raises a clear error, not NoMethodError" do
    mail = Mail.new do
      from "Blog no-reply@blog.example.com"
      to "alice@example.com"
      subject "Hi"
      body "Plain only"
    end
    brevo = delivery

    error = assert_raises(BrevoDelivery::Error) { brevo.deliver!(mail) }

    assert_match "the from header is not a valid email address", error.message
    assert_empty brevo.requests
  end

  test "refuses to send without an API key" do
    brevo = delivery(api_key: nil)

    error = assert_raises(BrevoDelivery::Error) { brevo.deliver!(reset_email) }

    assert_equal "BREVO_API_KEY is not set", error.message
    assert_empty brevo.requests
  end

  test "is registered as the :brevo delivery method with the key from BREVO_API_KEY" do
    assert_equal BrevoDelivery, ActionMailer::Base.delivery_methods[:brevo]
    assert_equal({ api_key: ENV["BREVO_API_KEY"] }, ActionMailer::Base.brevo_settings)
  end

  test "the real request uses TLS and timeouts" do
    assert_equal "https", BrevoDelivery::ENDPOINT.scheme
    assert_equal 5, BrevoDelivery::OPEN_TIMEOUT
    assert_equal 15, BrevoDelivery::READ_TIMEOUT
  end
end

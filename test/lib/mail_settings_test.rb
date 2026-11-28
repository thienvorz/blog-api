require "test_helper"

class MailSettingsTest < ActiveSupport::TestCase
  VALID = {
    app_url: "https://blog.example.com",
    from: "Blog <no-reply@blog.example.com>",
    delivery_method: "resend",
    delivery_methods: %i[smtp sendmail file test resend]
  }.freeze

  def problems(**overrides)
    MailSettings.problems(**VALID, **overrides)
  end

  test "complete settings have no problems" do
    assert_empty problems
  end

  test "every missing setting is reported" do
    errors = problems(app_url: "", from: "", delivery_method: nil)

    assert_equal 3, errors.size
    assert_match "APP_URL is not set", errors[0]
    assert_match "MAIL_FROM is not set", errors[1]
    assert_match "MAIL_DELIVERY_METHOD is not set", errors[2]
  end

  test "a delivery method that no gem registered is reported" do
    errors = problems(delivery_method: "postmark")

    assert_equal 1, errors.size
    assert_match "MAIL_DELIVERY_METHOD postmark is not a registered delivery method", errors.first
    assert_match "registered: smtp, sendmail, file, test, resend", errors.first
  end

  test "brevo needs BREVO_API_KEY" do
    settings = { delivery_method: "brevo", delivery_methods: %i[smtp brevo] }

    assert_equal [ "BREVO_API_KEY is not set (needed by MAIL_DELIVERY_METHOD brevo)" ], problems(**settings, env: {})
    assert_equal [ "BREVO_API_KEY is not set (needed by MAIL_DELIVERY_METHOD brevo)" ], problems(**settings, env: { "BREVO_API_KEY" => " " })
    assert_empty problems(**settings, env: { "BREVO_API_KEY" => "xkeysib-..." })
  end

  test "APP_URL must be an absolute http(s) origin" do
    %w[https://blog.example.com https://blog.example.com/ http://localhost:5173].each do |url|
      assert MailSettings.valid_app_url?(url), url
    end

    [ "blog.example.com", "/reset", "javascript:alert(1)", "ftp://blog.example.com",
      "https://", "https://blog.example.com/app", "https://blog.example.com?x=1",
      "https://user:pass@blog.example.com", "https://blog.example.com/#x", "http://exa mple.com" ].each do |url|
      assert_not MailSettings.valid_app_url?(url), url
      assert_match "APP_URL must be an absolute http(s) URL", problems(app_url: url).first
    end
  end

  test "MAIL_FROM must be one address the Mail gem can parse" do
    [ "Blog <no-reply@example.com>", "no-reply@example.com", " Blog <no-reply@example.com> ",
      "Blog của Thiện <no-reply@example.com>", "\"Blog, Inc.\" <no-reply@example.com>",
      "Thien's Blog <no-reply@example.com>", "Blog <no-reply@localhost>" ].each do |from|
      assert MailSettings.valid_from?(from), from
    end

    # Unparseable (Mail keeps them as plain text with no address), no
    # address, or more than one address.
    [ "Blog no-reply@example.com", "Blog <no-reply@example.com", "Blog + no-reply@example.com",
      "Blog: <no-reply@example.com>", "Blog", "Blog <>", "Blog <no-reply>",
      "Blog, Inc. <no-reply@example.com>", "a@example.com, b@example.com" ].each do |from|
      assert_not MailSettings.valid_from?(from), from
      assert_match "MAIL_FROM must be one email address", problems(from: from).sole
    end
  end

  test "test environment defaults point at the local frontend" do
    mail = Rails.configuration.x.mail

    assert_equal "http://localhost:5173", mail.app_url
    assert_equal "Blog <no-reply@localhost>", mail.from
  end
end

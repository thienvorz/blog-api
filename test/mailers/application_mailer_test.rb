require "test_helper"

class ApplicationMailerTest < ActionMailer::TestCase
  class ExampleMailer < ApplicationMailer
    def hello
      mail(to: "alice@example.com", subject: "Hello") { |format| format.text { render plain: "Hello" } }
    end
  end

  test "emails are sent from MAIL_FROM" do
    email = ExampleMailer.hello

    assert_equal [ "no-reply@localhost" ], email.from
    assert_equal "Blog <no-reply@localhost>", email[:from].value
  end

  test "the sender is read per message" do
    mail = Rails.configuration.x.mail
    original = mail.from
    mail.from = "Other <other@example.com>"

    assert_equal [ "other@example.com" ], ExampleMailer.hello.from
  ensure
    mail.from = original
  end

  test "test jobs are enqueued, not run inline" do
    assert_enqueued_emails 1 do
      ExampleMailer.hello.deliver_later
    end
  end
end

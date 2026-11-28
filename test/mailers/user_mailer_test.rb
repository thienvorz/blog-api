require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  # The one link to the frontend in both parts of +email+, and its token.
  # The token is in the fragment (#token=...), which browsers don't send to
  # servers, never in the query string, which ends up in request logs.
  def link_and_token(email, path)
    pattern = %r{http://localhost:5173#{Regexp.escape(path)}#token=[^\s"<]+}
    text_link = email.text_part.body.to_s[pattern]
    html_link = CGI.unescapeHTML(email.html_part.body.to_s[pattern].to_s)

    assert text_link, "no #{path}#token= link in the text part"
    assert_equal text_link, html_link, "the parts link to different URLs"
    assert_equal 1, email.text_part.body.to_s.scan(pattern).size

    uri = URI.parse(text_link)
    assert_nil uri.query, "the link has a query string"
    assert_no_match "?token=", email.text_part.body.to_s
    assert_no_match "?token=", email.html_part.body.to_s

    [ text_link, URI.decode_www_form(uri.fragment).to_h.fetch("token") ]
  end

  test "password_reset links to the frontend with a token for the user" do
    alice = users(:alice)
    email = UserMailer.password_reset(alice)

    assert_equal [ "alice@example.com" ], email.to
    assert_equal [ "no-reply@localhost" ], email.from
    assert_equal "Reset your password", email.subject
    assert_match "expires in 15 minutes", email.text_part.body.to_s
    assert_match "Hi alice,", email.html_part.body.to_s

    _link, token = link_and_token(email, "/reset-password")
    assert_equal alice, User.find_by_token_for(:password_reset, token)
    assert_nil User.find_by_token_for(:email_verification, token)
  end

  test "email_verification links to the frontend with a token for the user's email" do
    user = users(:unverified)
    email = UserMailer.email_verification(user)

    assert_equal [ "unverified@example.com" ], email.to
    assert_equal "Verify your email address", email.subject
    assert_match "expires in 24 hours", email.text_part.body.to_s
    assert_match "unverified@example.com is your email address", email.text_part.body.to_s

    _link, token = link_and_token(email, "/verify-email")
    assert_equal user, User.find_by_token_for(:email_verification, token)
  end

  test "links use APP_URL" do
    mail = Rails.configuration.x.mail
    original = mail.app_url
    mail.app_url = "https://blog.example.com"

    link = UserMailer.password_reset(users(:alice)).text_part.body.to_s[%r{\S+/reset-password#token=\S+}]

    assert link.start_with?("https://blog.example.com/reset-password#token="), link
  ensure
    mail.app_url = original
  end

  test "the job carries only the user, and the token is made when the email is delivered" do
    alice = users(:alice)

    UserMailer.password_reset(alice).deliver_later

    job = enqueued_jobs.sole
    assert_equal [ "UserMailer", "password_reset", "deliver_now" ], job[:args].first(3)
    assert_equal({ "_aj_globalid" => alice.to_global_id.to_s }, job[:args].last["args"].sole)

    # A password change between enqueueing and delivery doesn't break the link.
    alice.update!(password: "new-password1")
    perform_enqueued_jobs

    _link, token = link_and_token(ActionMailer::Base.deliveries.sole, "/reset-password")
    assert_equal alice, User.find_by_token_for(:password_reset, token)
  end

  test "previews render" do
    preview = UserMailerPreview.new

    assert_equal "Reset your password", preview.password_reset.subject
    assert_equal "Verify your email address", preview.email_verification.subject
  end
end

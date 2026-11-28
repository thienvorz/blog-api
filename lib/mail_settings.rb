require "mail"

# Checks the outgoing-email settings (config/initializers/mail.rb): the
# frontend URL that links in emails point to, the sender, and the delivery
# method. Production refuses to boot when #problems is not empty.
module MailSettings
  # ENV variables a delivery method needs besides MAIL_DELIVERY_METHOD.
  PROVIDER_ENV = { "brevo" => %w[BREVO_API_KEY] }.freeze

  module_function

  # Error messages for the given settings; empty when they are usable.
  # +delivery_methods+ are the registered ones (ActionMailer::Base.delivery_methods.keys).
  def problems(app_url:, from:, delivery_method:, delivery_methods:, env: ENV)
    errors = []

    if app_url.blank?
      errors << "APP_URL is not set: the frontend's URL that links in emails point to, e.g. https://blog.example.com"
    elsif !valid_app_url?(app_url)
      errors << "APP_URL must be an absolute http(s) URL without a path, query or credentials: #{app_url}"
    end

    if from.blank?
      errors << "MAIL_FROM is not set: the sender of every email, e.g. Blog <no-reply@blog.example.com>"
    elsif !valid_from?(from)
      errors << "MAIL_FROM must be one email address, optionally with a name: Blog <no-reply@blog.example.com> " \
                "(the address in < >; put a name with a comma or colon in double quotes): #{from}"
    end

    if delivery_method.blank?
      errors << "MAIL_DELIVERY_METHOD is not set: the Action Mailer delivery method of the email provider (see README \"Email\")"
    elsif !delivery_methods.map(&:to_s).include?(delivery_method.to_s)
      errors << "MAIL_DELIVERY_METHOD #{delivery_method} is not a registered delivery method " \
                "(is the provider's gem in the Gemfile?); registered: #{delivery_methods.join(", ")}"
    else
      PROVIDER_ENV.fetch(delivery_method.to_s, []).select { |name| env[name].blank? }.each do |name|
        errors << "#{name} is not set (needed by MAIL_DELIVERY_METHOD #{delivery_method})"
      end
    end

    errors
  end

  # True when the Mail gem reads +from+ as exactly one address. A value it
  # can't parse (e.g. "Blog no-reply@x" or "Blog <no-reply@x") becomes an
  # unstructured header with no address, and every delivery would fail.
  def valid_from?(from)
    field = Mail::Field.new("From", from, "UTF-8").field
    return false unless field.respond_to?(:addrs) && field.addrs.size == 1

    local, domain = field.addrs.first.address.to_s.split("@", 2)
    local.present? && domain.present? && !domain.include?("@")
  rescue Mail::Field::ParseError
    false
  end

  def valid_app_url?(url)
    uri = URI.parse(url)
    uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil? &&
      uri.path.in?([ "", "/" ]) && uri.query.nil? && uri.fragment.nil?
  rescue URI::InvalidURIError
    false
  end
end

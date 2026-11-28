# Rails' rate_limit with this API's store and error response:
#
#   limit_rate to: 3, within: 1.hour, by: -> { ... }, name: "forgot-email", only: :create
#
# Over the limit: 429 { "errors": { "base": [...] } } with Retry-After (the
# whole window, an upper bound). Each limit on a controller needs its own
# +name+, or they share one counter.
#
# Client IPs: in production every request arrives through the Cloudflare
# Worker, which doesn't forward the browser's IP, so request.remote_ip is
# shared by many users. Limits by IP are therefore only a generous backstop;
# the real limits are per account (email or user). README "Rate limits".
module RateLimited
  extend ActiveSupport::Concern

  class_methods do
    def limit_rate(to:, within:, by:, name:, **options)
      rate_limit to: to, within: within, by: by, name: name,
                 store: Rails.configuration.x.rate_limit_store || Rails.cache,
                 with: -> { render_rate_limited(within) }, **options
    end
  end

  private
    def render_rate_limited(within)
      response.headers["Retry-After"] = within.to_i.to_s
      render_errors({ base: [ "Too many requests: try again later" ] }, status: :too_many_requests)
    end

    # An email address as a rate-limit key: normalized like User#email and
    # hashed, so addresses never end up in the cache store.
    def email_rate_limit_key(email)
      OpenSSL::Digest::SHA256.hexdigest(email.to_s.strip.downcase)
    end
end

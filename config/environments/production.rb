require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Store uploaded files in Cloudflare R2 (see config/storage.yml). Never :local:
  # the container disk is ephemeral, so files written there would be lost.
  config.active_storage.service = :cloudflare

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  # Required: TLS ends at the Cloudflare Worker, and without this Rails sees
  # plain HTTP and silently refuses to set the Secure refresh-token cookie.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  # config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Rails.cache (also the store of the rate limits) is Rails' default file
  # store, spelled out here. It is on the container's disk: per instance, and
  # emptied by every deploy and every spin-down of the free plan, which only
  # resets the rate-limit counters. No Solid Cache, so the cache never touches
  # Neon. README "Email" has the trade-offs.
  config.cache_store = :file_store, Rails.root.join("tmp/cache")

  # Jobs (only emails, via deliver_later) run in a thread pool inside the Puma
  # process. No Solid Queue: its workers poll the database, which would keep
  # Neon's compute awake. Trade-off: a job that hasn't run yet is lost when
  # the process stops (deploy, crash, spin-down), and failed jobs aren't kept.
  # README "Email" explains it.
  config.active_job.queue_adapter = :async

  # Render's free plan blocks outgoing SMTP ports, so email goes through an
  # HTTP API provider. MAIL_DELIVERY_METHOD names its Action Mailer delivery
  # method (registered by the provider's gem); config/initializers/mail.rb
  # refuses to boot when it is missing or not registered. Settings such as the
  # API key also come from ENV (README "Email").
  config.action_mailer.delivery_method = ENV["MAIL_DELIVERY_METHOD"].to_sym if ENV["MAIL_DELIVERY_METHOD"].present?

  # Delivery errors make the job fail, so they show up in the log.
  config.action_mailer.raise_delivery_errors = true

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # List queries use strict_loading (Article.with_serialized_associations), so
  # a missing preload raises in development and tests. In production, log it
  # and load lazily instead of failing the request.
  config.active_record.action_on_strict_loading_violation = :log

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  # config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end

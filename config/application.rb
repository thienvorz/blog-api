require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Blog
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true

    # API-only apps have no cookie middleware. The refresh token travels in an
    # httpOnly cookie (see config/initializers/auth.rb), so add it back. No
    # session store is added: nothing else uses cookies.
    config.middleware.use ActionDispatch::Cookies

    # Active Storage's default routes include POST /rails/active_storage/direct_uploads
    # (unauthenticated: anyone could write files to the bucket) and the redirect
    # routes. config/routes.rb draws only the read-only proxy routes instead.
    config.active_storage.draw_routes = false
  end
end

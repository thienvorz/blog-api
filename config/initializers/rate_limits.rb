# Where the counters of controller rate limits (RateLimited concern) live.
#
# nil = Rails.cache, the default store of Rails' rate_limit. In production
# that is the file store in tmp/cache (config/environments/production.rb):
# fine for one instance with one Puma process, but every deploy and every
# spin-down of the free plan resets the counters.
#
# The test env's Rails.cache is a :null_store, where nothing is ever counted,
# so tests get their own memory store (cleared before each integration test).
Rails.application.configure do
  config.x.rate_limit_store = Rails.env.test? ? ActiveSupport::Cache::MemoryStore.new : nil
end

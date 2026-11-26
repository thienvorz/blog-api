# Fail fast in production when the R2 settings are missing, instead of booting
# and then failing on the first upload. SECRET_KEY_BASE_DUMMY is set by build
# steps that boot the app without real secrets.
if Rails.env.production? && ENV["SECRET_KEY_BASE_DUMMY"].blank?
  missing = %w[R2_ENDPOINT R2_BUCKET R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY].select { |name| ENV[name].blank? }
  raise "Active Storage (Cloudflare R2) is not configured; missing: #{missing.join(", ")}" if missing.any?
end

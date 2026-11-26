# Relative URLs for image variants, e.g.
#   /rails/active_storage/representations/proxy/<signed blob id>/<variation key>/avatar.png
# They are paths, not absolute URLs, because the frontend is served from the
# same origin (Vite proxy in development, the Cloudflare Worker in production).
# Files are streamed through Rails, so the bucket never needs to be public.
module ImageUrls
  module_function

  # { variant_name => path } for an attached image, or nil when none is attached.
  def variants(attachment, *names)
    return unless attachment.attached?

    names.index_with { |name| variant_path(attachment, name) }
  end

  def variant_path(attachment, name)
    return unless attachment.attached?

    blob = attachment.blob
    Rails.application.routes.url_helpers.rails_blob_representation_proxy_path(
      blob.signed_id, attachment.variant(name).variation.key, blob.filename
    )
  end
end

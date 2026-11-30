# Images inside article bodies (Markdown "![alt](url)").
#
# 1. The client uploads the file on its own (POST /api/v1/article_images),
#    before the article is saved. It becomes a plain blob, not attached to
#    anything yet, that remembers its uploader in its custom metadata.
# 2. The response is the relative proxy URL of a resized variant (#url), the
#    same kind of stable, signed path as cover images. Never a presigned R2
#    URL, which would expire.
# 3. When an article is created or its body changes, Article attaches every
#    blob whose URL appears in the body and that the article's author
#    uploaded (has_many_attached :body_images). So they are purged with the
#    article, and one removed from the body is purged after that save.
#    References to other blobs (another user's upload, someone's avatar or
#    cover) are ignored: never attached, so never purged by this article.
#
# Uploads that never end up in a saved body stay in storage: there is no
# cleanup job yet (README "Known limitations").
module BodyImage
  module_function

  # The variant every body image URL points to: originals are never linked.
  VARIANT = { resize_to_limit: [ 1600, 1600 ] }.freeze

  MAX_PER_ARTICLE = 20

  # Custom blob metadata holding the uploader's user id (a string: S3 object
  # metadata only takes strings). Custom metadata is copied to the object in
  # R2 as x-amz-meta-uploader, so the key has no underscore.
  UPLOADER_KEY = "uploader"

  # The stored name decides the variant's format, so it follows the type
  # detected from the file's bytes, not the name the client sent. It is also
  # the last URL segment, which stays free of characters Markdown would trip
  # over, such as parentheses or spaces.
  FILENAMES = {
    "image/jpeg" => "image.jpg",
    "image/png" => "image.png",
    "image/webp" => "image.webp"
  }.freeze

  # The signed blob id in a proxy URL anywhere in the text (Markdown image,
  # link or HTML attribute alike). A character class followed by a literal,
  # so it stays linear-time on 50,000-character bodies.
  SIGNED_ID_IN_URL = %r{/rails/active_storage/representations/proxy/([^/\s"'()<>\[\]\\]+)/}

  # Stores +file+ (an already validated upload) as a new unattached blob.
  def upload!(file, content_type:, user:)
    blob = ActiveStorage::Blob.new(filename: FILENAMES.fetch(content_type), content_type: content_type)
    blob.custom_metadata = { UPLOADER_KEY => user.id.to_s }
    blob.unfurl(file, identify: false)
    blob.save!
    blob.upload_without_unfurling(file)
    blob
  end

  # The relative URL to put in the Markdown.
  def url(blob)
    Rails.application.routes.url_helpers.rails_blob_representation_proxy_path(
      blob.signed_id, blob.variant(VARIANT).variation.key, blob.filename
    )
  end

  # Ids of the blobs whose proxy URLs appear in +text+, without duplicates
  # and without querying: signed ids are verified in memory, and anything
  # that isn't one (a typo, a forged id) is skipped.
  def blob_ids(text)
    text.to_s.scan(SIGNED_ID_IN_URL).flatten.uniq.filter_map { |signed_id| verified_blob_id(signed_id) }.uniq
  end

  # The blobs among +ids+ that +user_id+ uploaded as body images.
  def uploaded_blobs(ids, user_id)
    return [] if ids.empty?

    ActiveStorage::Blob.where(id: ids).select { |blob| uploaded_by?(blob, user_id) }
  end

  def uploaded_by?(blob, user_id)
    user_id.present? && blob.custom_metadata[UPLOADER_KEY] == user_id.to_s
  end

  # ActiveStorage::Blob.find_signed without its query. combine_signed_id_purposes
  # is :nodoc:, so BodyImageTest checks this against real signed ids.
  def verified_blob_id(signed_id)
    ActiveStorage::Blob.signed_id_verifier.verified(
      Rack::Utils.unescape_path(signed_id),
      purpose: ActiveStorage::Blob.combine_signed_id_purposes(:blob_id)
    )
  end
end

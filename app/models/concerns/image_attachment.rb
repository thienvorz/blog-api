# has_one_attached for user-uploaded images, with the validation every upload
# shares: JPEG, PNG or WebP only, at most 5 MB.
#
# The type is decided from the file's leading bytes (its signature), never from
# the filename or the Content-Type the client declared, so a text file renamed
# to photo.png is rejected. (Active Storage's own identification falls back to
# the extension when the bytes are not recognised, so it is not enough.)
#
#   has_one_attached_image :avatar, variants: { thumb: { resize_to_fill: [ 128, 128 ] } }
module ImageAttachment
  extend ActiveSupport::Concern

  CONTENT_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_BYTE_SIZE = 5.megabytes

  SIGNATURE_LENGTH = 12

  INVALID_TYPE_MESSAGE = "must be a JPEG, PNG or WebP image"
  TOO_LARGE_MESSAGE = "must be 5 MB or smaller"

  class_methods do
    def has_one_attached_image(name, variants:)
      has_one_attached name do |attachable|
        variants.each { |variant, transformations| attachable.variant variant, **transformations }
      end

      validate { validate_image_upload(name) }
    end
  end

  # Returns the MIME type matching the file signature, or nil if it is none of
  # the allowed image types.
  def self.detect_content_type(head)
    head = head.to_s.b
    if head.start_with?("\xFF\xD8\xFF".b)
      "image/jpeg"
    elsif head.start_with?("\x89PNG\r\n\x1A\n".b)
      "image/png"
    elsif head.byteslice(0, 4) == "RIFF" && head.byteslice(8, 4) == "WEBP"
      "image/webp"
    end
  end

  # The checks every upload gets, for code that stores a file without an
  # attachment (ArticleImagesController): the detected content type (nil when
  # not allowed) and the error messages, empty when the file is acceptable.
  def self.check_upload(head, byte_size)
    content_type = detect_content_type(head)
    errors = []
    errors << INVALID_TYPE_MESSAGE unless content_type
    errors << TOO_LARGE_MESSAGE if byte_size.to_i > MAX_BYTE_SIZE
    [ content_type, errors ]
  end

  private
    # Only validates a newly assigned file; removing an image or saving other
    # attributes leaves the current attachment alone.
    def validate_image_upload(name)
      change = attachment_changes[name.to_s]
      return unless change.is_a?(ActiveStorage::Attached::Changes::CreateOne)

      blob = change.blob
      content_type, messages = ImageAttachment.check_upload(read_upload_signature(change), blob.byte_size)
      # Store (and later serve) the detected type, not the declared one.
      blob.content_type = content_type if content_type && blob.new_record?
      messages.each { |message| errors.add(name, message) }
    end

    def read_upload_signature(change)
      io = change.attachable.is_a?(Hash) ? change.attachable[:io] : change.attachable

      if io.respond_to?(:read) && io.respond_to?(:rewind)
        io.rewind
        io.read(SIGNATURE_LENGTH).tap { io.rewind }
      elsif change.blob.persisted?
        change.blob.download_chunk(0...SIGNATURE_LENGTH)
      end
    end
end

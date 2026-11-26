require "test_helper"

class ImageAttachmentTest < ActiveSupport::TestCase
  test "detects JPEG, PNG and WebP from their signatures" do
    assert_equal "image/png", ImageAttachment.detect_content_type(file_fixture("avatar.png").binread)
    assert_equal "image/jpeg", ImageAttachment.detect_content_type(file_fixture("cover.jpg").binread)
    assert_equal "image/webp", ImageAttachment.detect_content_type(file_fixture("photo.webp").binread)
  end

  test "returns nil for anything else" do
    assert_nil ImageAttachment.detect_content_type(file_fixture("image.gif").binread)
    assert_nil ImageAttachment.detect_content_type(file_fixture("not_an_image.png").binread)
    assert_nil ImageAttachment.detect_content_type("RIFF\0\0\0\0WAVE") # RIFF, but audio
    assert_nil ImageAttachment.detect_content_type("")
    assert_nil ImageAttachment.detect_content_type(nil)
  end
end

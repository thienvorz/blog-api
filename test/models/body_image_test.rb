require "test_helper"

class BodyImageTest < ActiveSupport::TestCase
  def upload_blob(user = users(:alice), fixture = "cover.jpg")
    path = file_fixture(fixture)
    File.open(path, "rb") do |file|
      BodyImage.upload!(file, content_type: ImageAttachment.detect_content_type(path.binread), user: user)
    end
  end

  test "the URL pattern is linear-time" do
    assert Regexp.linear_time?(BodyImage::SIGNED_ID_IN_URL)
  end

  test "upload! stores an unattached blob with its uploader and the detected type" do
    blob = upload_blob(users(:alice), "photo.webp").reload

    assert_equal "image/webp", blob.content_type
    assert_equal "image.webp", blob.filename.to_s
    assert_equal file_fixture("photo.webp").size, blob.byte_size
    assert_equal({ "uploader" => users(:alice).id.to_s }, blob.custom_metadata)
    assert blob.service.exist?(blob.key)
    assert_empty blob.attachments
  end

  test "verified_blob_id decodes real signed ids like find_signed, without a query" do
    blob = upload_blob

    assert_equal blob, ActiveStorage::Blob.find_signed(blob.signed_id)
    assert_queries_count(0) { assert_equal blob.id, BodyImage.verified_blob_id(blob.signed_id) }
  end

  test "blob_ids finds each blob once, in Markdown images, links and HTML" do
    first = upload_blob
    second = upload_blob(users(:alice), "avatar.png")
    text = <<~MD
      ![one](#{BodyImage.url(first)}) and again ![same](#{BodyImage.url(first)} "a title")
      [a link](#{BodyImage.url(second)})
      <img src="#{BodyImage.url(second)}">
    MD

    assert_equal [ first.id, second.id ], BodyImage.blob_ids(text)
  end

  test "blob_ids finds cover and avatar variant URLs too, since any blob can be referenced" do
    users(:bob).avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")
    url = ImageUrls.variant_path(users(:bob).avatar, :thumb)

    assert_equal [ users(:bob).avatar.blob.id ], BodyImage.blob_ids("![x](#{url})")
  end

  test "blob_ids skips forged, tampered and malformed ids" do
    blob = upload_blob
    signed_id = blob.signed_id
    prefix = "/rails/active_storage/representations/proxy"
    text = [
      "#{prefix}/#{signed_id}x/key/image.jpg",
      "#{prefix}/#{signed_id.sub(/--.*/, "--0000")}/key/image.jpg",
      "#{prefix}/not-a-signed-id/key/image.jpg",
      "#{prefix}/%ZZ%/key/image.jpg",
      "#{prefix}//key/image.jpg",
      "https://example.com/elsewhere/#{signed_id}/image.jpg",
      "#{prefix}/#{ActiveStorage::Blob.signed_id_verifier.generate(blob.id, purpose: "something_else")}/key/image.jpg",
      "#{prefix}/#{blob.signed_id(purpose: :other)}/key/image.jpg"
    ].join("\n")
    assert_equal [ blob.id ], BodyImage.blob_ids("#{prefix}/#{signed_id}/key/image.jpg"), "the control case matches"

    assert_empty BodyImage.blob_ids(text)
    assert_empty BodyImage.blob_ids(nil)
  end

  test "uploaded_blobs keeps only the given user's body image uploads" do
    mine = upload_blob(users(:alice))
    theirs = upload_blob(users(:bob))
    plain = ActiveStorage::Blob.create_and_upload!(io: file_fixture("cover.jpg").open("rb"), filename: "cover.jpg")

    assert_equal [ mine ], BodyImage.uploaded_blobs([ mine.id, theirs.id, plain.id ], users(:alice).id)
    assert_equal [], BodyImage.uploaded_blobs([ mine.id ], nil)
    assert_queries_count(0) { assert_equal [], BodyImage.uploaded_blobs([], users(:alice).id) }
  end
end

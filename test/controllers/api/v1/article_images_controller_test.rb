require "test_helper"

class Api::V1::ArticleImagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
  end

  def upload_image(file, user: @alice)
    post api_v1_article_images_path, params: { image: file }, headers: auth_headers(user)
  end

  test "requires login" do
    assert_no_difference "ActiveStorage::Blob.count" do
      post api_v1_article_images_path, params: { image: upload("cover.jpg") }
    end
    assert_unauthorized
  end

  test "requires a verified email" do
    assert_no_difference "ActiveStorage::Blob.count" do
      upload_image(upload("cover.jpg"), user: users(:unverified))
    end
    assert_response :forbidden
    assert json.dig("errors", "email_verification").present?
  end

  test "stores JPEG, PNG and WebP as unattached blobs and returns a relative proxy URL" do
    { "cover.jpg" => "image/jpeg", "avatar.png" => "image/png", "photo.webp" => "image/webp" }.each do |name, type|
      assert_difference "ActiveStorage::Blob.count", 1 do
        upload_image(upload(name))
      end

      assert_response :created
      assert_equal [ "url" ], json.keys
      url = json["url"]
      assert_match ACTIVE_STORAGE_VARIANT_PATH, url
      assert url.start_with?("/rails/active_storage/representations/proxy/"), "a relative proxy path, not #{url}"
      assert_no_match(/https?:|X-Amz|r2\.cloudflarestorage/i, url) # never a presigned storage URL

      blob = ActiveStorage::Blob.order(:id).last
      assert_equal type, blob.content_type
      assert_equal BodyImage::FILENAMES.fetch(type), blob.filename.to_s
      assert_empty blob.attachments
      assert BodyImage.uploaded_by?(blob, @alice.id)
      assert_equal [ blob.id ], BodyImage.blob_ids("![x](#{url})")
    end
  end

  test "the URL is stable and serves a resized image" do
    upload_image(upload("cover.jpg"))
    url = json["url"]
    blob = ActiveStorage::Blob.order(:id).last

    assert_equal url, BodyImage.url(blob.reload), "the same blob always gets the same URL"

    get url
    assert_response :ok
    assert_equal "image/jpeg", response.media_type
    image = Vips::Image.new_from_buffer(response.body, "")
    assert_equal [ 320, 180 ], [ image.width, image.height ] # resize_to_limit only shrinks
  end

  test "the stored type and name come from the file's bytes, not its declared type or name" do
    upload_image(upload("avatar.png", "image/jpeg"))

    assert_response :created
    blob = ActiveStorage::Blob.order(:id).last
    assert_equal "image/png", blob.content_type
    assert_equal "image.png", blob.filename.to_s
    assert json["url"].end_with?("/image.png")
  end

  test "rejects other file types with 422 and stores nothing" do
    [ upload("image.gif"), upload("not_an_image.png", "image/png") ].each do |file|
      assert_no_difference "ActiveStorage::Blob.count" do
        upload_image(file)
      end
      assert_response :unprocessable_content
      assert_equal({ "errors" => { "image" => [ "must be a JPEG, PNG or WebP image" ] } }, json)
    end
  end

  test "rejects files over 5 MB with 422 and stores nothing" do
    assert_no_difference "ActiveStorage::Blob.count" do
      upload_image(oversized_png_upload)
    end
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "image" => [ "must be 5 MB or smaller" ] } }, json)
  end

  test "rejects a value that is not a file upload" do
    blob_id = ActiveStorage::Blob.create_and_upload!(io: file_fixture("cover.jpg").open("rb"), filename: "c.jpg").signed_id

    post api_v1_article_images_path, params: { image: blob_id }, headers: auth_headers(@alice), as: :json

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "image" => [ "must be a file uploaded as multipart/form-data" ] } }, json)
  end

  test "a missing image is 400" do
    post api_v1_article_images_path, params: {}, headers: auth_headers(@alice), as: :json

    assert_response :bad_request
    assert_equal({ "errors" => { "image" => [ "is missing" ] } }, json)
  end

  test "is rate limited per user" do
    60.times do
      upload_image(upload("not_an_image.png")) # rejected files count too, and store nothing
      assert_response :unprocessable_content
    end

    upload_image(upload("cover.jpg"))
    assert_response :too_many_requests
    assert_equal 1.hour.to_i.to_s, response.headers["Retry-After"]

    upload_image(upload("cover.jpg"), user: users(:bob))
    assert_response :created
  end
end

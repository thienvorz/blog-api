require "test_helper"

# Images in article bodies: blobs uploaded with POST /article_images are
# attached to the article whose body references them (see BodyImage).
class Api::V1::ArticleBodyImagesTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
  end

  def upload_blob(user = @alice, fixture = "cover.jpg")
    path = file_fixture(fixture)
    File.open(path, "rb") do |file|
      BodyImage.upload!(file, content_type: ImageAttachment.detect_content_type(path.binread), user: user)
    end
  end

  def body_with(*blobs)
    "Some text before the pictures.\n\n" + blobs.map { |blob| "![photo](#{BodyImage.url(blob)})" }.join("\n\n")
  end

  def create_article(body, user: @alice)
    post api_v1_articles_path, params: { article: { title: "Pictures", body: body, status: "public" } },
         headers: auth_headers(user), as: :json
  end

  def update_body(article, body, user: @alice)
    patch api_v1_article_path(article), params: { article: { body: body } }, headers: auth_headers(user), as: :json
  end

  test "create attaches the author's uploads referenced in the body" do
    first = upload_blob
    second = upload_blob(@alice, "avatar.png")

    create_article(body_with(first, second, first))

    assert_response :created
    article = Article.find(json["id"])
    assert_equal [ first, second ].sort_by(&:id), article.body_images.blobs.sort_by(&:id)
    assert_equal body_with(first, second, first), json["body"], "the body is stored unchanged"
  end

  test "the article JSON is unchanged: no body image field" do
    create_article(body_with(upload_blob))

    assert_response :created
    assert_not json.key?("body_images")
    get api_v1_article_path(json["id"])
    assert_not json.key?("body_images")
  end

  test "create ignores blobs the author didn't upload as body images" do
    bobs_upload = upload_blob(@bob)
    @bob.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")
    avatar_url = ImageUrls.variant_path(@bob.avatar, :thumb)
    plain_blob = ActiveStorage::Blob.create_and_upload!(io: file_fixture("cover.jpg").open("rb"), filename: "cover.jpg")

    create_article("#{body_with(bobs_upload, plain_blob)}\n\n![avatar](#{avatar_url})")

    assert_response :created
    assert_empty Article.find(json["id"]).body_images
    assert_empty bobs_upload.reload.attachments
    assert_equal [ "avatar" ], @bob.avatar.blob.reload.attachments.map(&:name)
  end

  test "an article without images gets no attachments" do
    create_article("Just words, no pictures at all.")

    assert_response :created
    assert_empty Article.find(json["id"]).body_images
  end

  test "at most 20 images per article" do
    blobs = Array.new(BodyImage::MAX_PER_ARTICLE) { upload_blob }

    create_article(body_with(*blobs))
    assert_response :created
    assert_equal 20, Article.find(json["id"]).body_images.count

    assert_no_difference [ "Article.count", "ActiveStorage::Attachment.count" ] do
      create_article(body_with(*blobs, upload_blob))
    end
    assert_response :unprocessable_content
    assert_equal({ "errors" => { "body" => [ "can contain at most 20 images" ] } }, json)
  end

  test "the limit counts every distinct Active Storage image, not only the author's" do
    blobs = Array.new(BodyImage::MAX_PER_ARTICLE) { upload_blob }

    create_article(body_with(*blobs, upload_blob(@bob)))

    assert_response :unprocessable_content
  end

  test "an update over the limit changes nothing" do
    article = articles(:alice_public)
    old_body = article.body

    update_body(article, body_with(*Array.new(21) { upload_blob }))

    assert_response :unprocessable_content
    assert_equal old_body, article.reload.body
    assert_empty article.body_images
  end

  test "update attaches added images and purges removed ones after the save" do
    kept = upload_blob
    removed = upload_blob
    added = upload_blob
    create_article(body_with(kept, removed))
    article = Article.find(json["id"])

    perform_enqueued_jobs do
      update_body(article, body_with(kept, added))
    end

    assert_response :ok
    assert_equal [ kept, added ].sort_by(&:id), article.reload.body_images.blobs.sort_by(&:id)
    assert_not ActiveStorage::Blob.exists?(removed.id)
    assert_not removed.service.exist?(removed.key)
  end

  test "a removed image used by another article is not purged" do
    shared = upload_blob
    create_article(body_with(shared))
    first = Article.find(json["id"])
    create_article(body_with(shared))
    second = Article.find(json["id"])

    perform_enqueued_jobs do
      update_body(first, "No pictures any more, sorry.")
    end

    assert_response :ok
    assert_empty first.reload.body_images
    assert_equal [ shared ], second.body_images.blobs
    assert shared.service.exist?(shared.key)
  end

  test "updating other fields leaves the body images alone" do
    blob = upload_blob
    create_article(body_with(blob))
    article = Article.find(json["id"])

    patch api_v1_article_path(article), params: { article: { title: "New title" } }, headers: auth_headers(@alice), as: :json

    assert_response :ok
    assert_equal [ blob ], article.reload.body_images.blobs
  end

  test "images stay attached after Active Storage analyses them and the body is edited" do
    blob = upload_blob
    perform_enqueued_jobs do
      create_article(body_with(blob))
    end
    article = Article.find(json["id"])
    assert blob.reload.analyzed?, "the attachment enqueues AnalyzeJob"
    assert BodyImage.uploaded_by?(blob, @alice.id), "analysis keeps the custom metadata"

    update_body(article, "#{body_with(blob)}\n\nAn extra paragraph.")

    assert_response :ok
    assert_equal [ blob ], article.reload.body_images.blobs
  end

  test "destroying the article purges its body images" do
    blob = upload_blob
    create_article(body_with(blob))
    article_id = json["id"]

    perform_enqueued_jobs do
      delete api_v1_article_path(article_id), headers: auth_headers(@alice)
    end

    assert_response :no_content
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not blob.service.exist?(blob.key)
  end

  test "the list excerpt contains no image syntax" do
    blob = upload_blob
    create_article("Before the picture. #{body_with(blob)}\n\n![Uploading…]()\n\nAfter the picture.")
    article_id = json["id"]

    get api_v1_articles_path, as: :json

    excerpt = json["articles"].find { |article| article["id"] == article_id }.fetch("excerpt")
    assert_equal "Before the picture. Some text before the pictures. After the picture.", excerpt
  end
end

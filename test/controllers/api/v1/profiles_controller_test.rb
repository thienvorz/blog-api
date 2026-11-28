require "test_helper"

class Api::V1::ProfilesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
  end

  # --- GET /api/v1/me --------------------------------------------------------

  test "show returns the current user's own profile, including email" do
    get api_v1_me_path, headers: auth_headers(@alice), as: :json

    assert_response :ok
    assert_equal(
      { "id" => @alice.id, "username" => "alice", "email" => "alice@example.com",
        "email_verified_at" => "2026-01-01T00:00:00.000Z", "avatar" => nil },
      json.except("created_at")
    )
  end

  test "show requires authentication" do
    get api_v1_me_path, as: :json
    assert_unauthorized
  end

  # --- PATCH /api/v1/me: username and email ----------------------------------

  test "update changes username and email" do
    patch api_v1_me_path, params: { user: { username: "Alice_2", email: "New@Example.com" } }, headers: auth_headers(@alice), as: :json

    assert_response :ok
    assert_equal [ "Alice_2", "new@example.com" ], json.values_at("username", "email")
    assert_equal [ "Alice_2", "new@example.com" ], @alice.reload.values_at(:username, :email)
    # The new address is not verified yet, and gets a verification email.
    assert_nil json["email_verified_at"]
    assert_nil @alice.email_verified_at
    assert_enqueued_email_with UserMailer, :email_verification, args: [ @alice ]
  end

  test "update keeps the verification when the email stays the same, and sends nothing" do
    patch api_v1_me_path, params: { user: { username: "Alice_2", email: "ALICE@example.com" } }, headers: auth_headers(@alice), as: :json

    assert_response :ok
    assert_equal "2026-01-01T00:00:00.000Z", json["email_verified_at"]
    assert_no_enqueued_emails
  end

  test "a failed update sends no verification email" do
    patch api_v1_me_path, params: { user: { email: "bob@example.com" } }, headers: auth_headers(@alice), as: :json

    assert_response :unprocessable_content
    assert_no_enqueued_emails
    assert @alice.reload.email_verified?
  end

  test "email_verified_at can't be set through the profile" do
    user = users(:unverified)

    patch api_v1_me_path, params: { user: { username: "verified_now", email_verified_at: Time.current } }, headers: auth_headers(user), as: :json

    assert_response :ok
    assert_nil user.reload.email_verified_at
  end

  test "update accepts unwrapped JSON attributes" do
    patch api_v1_me_path, params: { username: "alice_renamed" }, headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal "alice_renamed", @alice.reload.username
  end

  test "update may change only the case of the user's own username" do
    patch api_v1_me_path, params: { user: { username: "ALICE" } }, headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert_equal "ALICE", @alice.reload.username
  end

  test "update rejects a username taken by another user, ignoring case" do
    patch api_v1_me_path, params: { user: { username: "bob_builder" } }, headers: auth_headers(@alice), as: :json

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "username" => [ "has already been taken" ] } }, json)
    assert_equal "alice", @alice.reload.username
  end

  test "the database also enforces case-insensitive username uniqueness" do
    assert_raises(ActiveRecord::RecordNotUnique) { @alice.update_column(:username, "BOB_BUILDER") }
  end

  test "update returns 422 for an invalid username or a taken email" do
    patch api_v1_me_path, params: { user: { username: "x!", email: "BOB@example.com" } }, headers: auth_headers(@alice), as: :json

    assert_response :unprocessable_content
    assert_equal [ "is too short (minimum is 3 characters)", "may only contain letters, digits and underscores" ], json.dig("errors", "username")
    assert_equal [ "has already been taken" ], json.dig("errors", "email")
  end

  test "update ignores password params" do
    patch api_v1_me_path, params: { user: { username: "alice", password: "new-password" } }, headers: auth_headers(@alice), as: :json
    assert_response :ok
    assert @alice.reload.authenticate("password123")
  end

  test "update requires authentication" do
    patch api_v1_me_path, params: { user: { username: "hacker" } }, as: :json
    assert_unauthorized
  end

  # --- PATCH /api/v1/me: avatar uploads --------------------------------------

  test "update uploads a PNG, JPEG or WebP avatar and returns relative variant URLs" do
    { "avatar.png" => "image/png", "cover.jpg" => "image/jpeg", "photo.webp" => "image/webp" }.each do |file, type|
      patch api_v1_me_path, params: { user: { avatar: upload(file) } }, headers: auth_headers(@alice)

      assert_response :ok, "#{file}: #{response.body}"
      assert_equal %w[thumb tiny], json["avatar"].keys.sort
      assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("avatar", "thumb")
      assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("avatar", "tiny")
      assert_equal type, @alice.reload.avatar.content_type
    end
  end

  test "the avatar variant URLs serve resized images" do
    patch api_v1_me_path, params: { user: { avatar: upload("avatar.png") } }, headers: auth_headers(@alice)
    assert_response :ok
    urls = json["avatar"]

    { "thumb" => 128, "tiny" => 40 }.each do |variant, size|
      get urls.fetch(variant)

      assert_response :ok
      assert_equal "image/png", response.media_type
      image = Vips::Image.new_from_buffer(response.body, "")
      assert_equal [ size, size ], [ image.width, image.height ]
    end
  end

  test "update replaces an existing avatar" do
    patch api_v1_me_path, params: { user: { avatar: upload("avatar.png") } }, headers: auth_headers(@alice)
    first_blob = @alice.reload.avatar.blob

    patch api_v1_me_path, params: { user: { avatar: upload("photo.webp") } }, headers: auth_headers(@alice)

    assert_response :ok
    assert_not_equal first_blob, @alice.reload.avatar.blob
    assert_equal "photo.webp", @alice.avatar.filename.to_s
  end

  test "update with remove_avatar removes the avatar" do
    @alice.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")

    patch api_v1_me_path, params: { user: { remove_avatar: "true" } }, headers: auth_headers(@alice)

    assert_response :ok
    assert_nil json["avatar"]
    assert_not @alice.reload.avatar.attached?
  end

  test "update without avatar params keeps the avatar, and an empty file field is ignored" do
    @alice.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")

    patch api_v1_me_path, params: { user: { username: "alice_x", avatar: "", remove_avatar: "false" } }, headers: auth_headers(@alice)

    assert_response :ok
    assert @alice.reload.avatar.attached?
  end

  test "update rejects a disallowed image type with 422" do
    patch api_v1_me_path, params: { user: { avatar: upload("image.gif") } }, headers: auth_headers(@alice)

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "avatar" => [ "must be a JPEG, PNG or WebP image" ] } }, json)
    assert_not @alice.reload.avatar.attached?
  end

  test "update checks the real content, not the extension or declared content type" do
    patch api_v1_me_path, params: { user: { avatar: upload("not_an_image.png", "image/png") } }, headers: auth_headers(@alice)

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "avatar" => [ "must be a JPEG, PNG or WebP image" ] } }, json)
  end

  test "update stores the detected content type, not the declared one" do
    patch api_v1_me_path, params: { user: { avatar: upload("avatar.png", "image/jpeg") } }, headers: auth_headers(@alice)

    assert_response :ok
    assert_equal "image/png", @alice.reload.avatar.content_type
  end

  test "update rejects an avatar over 5 MB with 422" do
    assert_no_difference "ActiveStorage::Blob.count" do
      patch api_v1_me_path, params: { user: { avatar: oversized_png_upload } }, headers: auth_headers(@alice)
    end

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "avatar" => [ "must be 5 MB or smaller" ] } }, json)
  end

  test "a failed avatar upload does not apply the other changes" do
    patch api_v1_me_path, params: { user: { username: "renamed", avatar: upload("image.gif") } }, headers: auth_headers(@alice)

    assert_response :unprocessable_content
    assert_equal "alice", @alice.reload.username
  end

  # A string would be treated as a signed blob id, letting a client attach a
  # blob owned by someone else (signed ids are visible in every image URL).
  test "update rejects an avatar that is not a file upload" do
    @bob.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")

    patch api_v1_me_path, params: { user: { avatar: @bob.avatar.blob.signed_id } }, headers: auth_headers(@alice), as: :json

    assert_response :unprocessable_content
    assert_equal({ "errors" => { "avatar" => [ "must be a file uploaded as multipart/form-data" ] } }, json)
    assert_not @alice.reload.avatar.attached?
  end
end

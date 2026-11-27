require "test_helper"

class Api::V1::UsersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
  end

  test "show returns the public profile and only public articles" do
    get api_v1_user_path("alice"), as: :json

    assert_response :ok
    assert_equal %w[articles meta user], json.keys.sort
    assert_equal %w[avatar created_at id username], json["user"].keys.sort
    assert_equal "alice", json.dig("user", "username")
    assert_equal [ articles(:alice_public).id ], json["articles"].map { |article| article["id"] }
    assert_equal({ "page" => 1, "per_page" => 10, "total_count" => 1, "total_pages" => 1 }, json["meta"])
  end

  test "show lists articles with a plain-text excerpt instead of the Markdown body" do
    articles(:alice_public).update!(body: "## Intro\n\nA **public** article with [a link](https://example.com).")

    get api_v1_user_path("alice"), as: :json

    article = json["articles"].first
    assert_equal %w[author comments_count cover_image created_at excerpt id liked_by_me likes_count path_param slug status title updated_at user_id], article.keys.sort
    assert_equal "Intro A public article with a link.", article["excerpt"]
    assert_equal "#{articles(:alice_public).id}-alice-public", article["path_param"]
  end

  test "show sets liked_by_me for the signed-in viewer and false for guests" do
    get api_v1_user_path("alice"), as: :json
    assert_equal [ 1, 1, false ], json["articles"].first.values_at("likes_count", "comments_count", "liked_by_me")

    get api_v1_user_path("alice"), headers: auth_headers(users(:bob)), as: :json
    assert_equal [ 1, 1, true ], json["articles"].first.values_at("likes_count", "comments_count", "liked_by_me")
  end

  test "show never exposes the email, even to the profile's owner" do
    [ {}, auth_headers(@alice) ].each do |headers|
      get api_v1_user_path("alice"), headers: headers, as: :json

      assert_response :ok
      assert_not json["user"].key?("email")
      assert_not_includes response.body, "alice@example.com"
      assert_equal [ articles(:alice_public).id ], json["articles"].map { |article| article["id"] }
    end
  end

  test "show looks the username up case-insensitively" do
    get api_v1_user_path("bob_builder"), as: :json
    assert_response :ok
    assert_equal "Bob_Builder", json.dig("user", "username")
  end

  test "show includes avatar and cover image URLs" do
    @alice.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png")
    articles(:alice_public).cover_image.attach(io: file_fixture("cover.jpg").open, filename: "cover.jpg")

    get api_v1_user_path("alice"), as: :json

    assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("user", "avatar", "thumb")
    assert_match ACTIVE_STORAGE_VARIANT_PATH, json.dig("articles", 0, "cover_image", "card")
    assert_equal json.dig("user", "avatar"), json.dig("articles", 0, "author", "avatar")
  end

  test "show returns 404 for an unknown username" do
    get api_v1_user_path("nobody"), as: :json
    assert_response :not_found
    assert_equal({ "errors" => { "user" => [ "not found" ] } }, json)
  end
end

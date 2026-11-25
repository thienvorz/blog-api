require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "normalizes email and enforces case-insensitive uniqueness" do
    user = User.new(email: "  ALICE@Example.COM ", password: "password123")
    assert_equal "alice@example.com", user.email
    assert_not user.valid?
    assert_includes user.errors[:email], "has already been taken"
  end

  test "authenticate_by checks the password" do
    assert_equal users(:alice), User.authenticate_by(email: "alice@example.com", password: "password123")
    assert_nil User.authenticate_by(email: "alice@example.com", password: "wrong")
  end
end

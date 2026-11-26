require "test_helper"
require Rails.root.join("db/migrate/20261125141005_backfill_usernames")

# The naming rules of the data migration (the migration itself has already run
# against the test schema, so only its helpers are exercised here).
class BackfillUsernamesTest < ActiveSupport::TestCase
  setup { @migration = BackfillUsernames.new }

  def base(email) = @migration.send(:base_username, email)
  def unique(base, taken) = @migration.send(:unique_username, base, taken.to_set)

  test "derives a valid username from the email prefix" do
    assert_equal "alice", base("alice@example.com")
    assert_equal "j_doe_tag", base("j.doe+tag@example.com")
    assert_equal "ab_user", base("ab@example.com")
    assert_equal "a" * 30, base("#{"a" * 40}@example.com")

    [ "alice@example.com", "j.doe+tag@example.com", "ab@example.com", "#{"é" * 40}@example.com" ].each do |email|
      assert_match User::USERNAME_FORMAT, base(email), email
      assert_includes 3..30, base(email).length, email
    end
  end

  test "appends a counter when taken (case-insensitively), staying within 30 characters" do
    assert_equal "alice", unique("alice", [])
    assert_equal "Alice_2", unique("Alice", [ "alice" ])
    assert_equal "alice_3", unique("alice", [ "alice", "alice_2" ])
    assert_equal "#{"a" * 28}_2", unique("a" * 30, [ "a" * 30 ])
  end
end

require "test_helper"
require Rails.root.join("db/migrate/20261128180002_backfill_email_verified_at")

# The data migration has already run against the test schema, so these tests
# clear some verifications again and rerun its #up.
class BackfillEmailVerifiedAtTest < ActiveSupport::TestCase
  def run_backfill
    ActiveRecord::Migration.suppress_messages { BackfillEmailVerifiedAt.new.up }
  end

  test "marks every unverified user as verified without touching updated_at" do
    user = users(:unverified)
    updated_at = user.updated_at
    freeze_time

    run_backfill

    user.reload
    assert_equal Time.current, user.email_verified_at
    assert_equal updated_at, user.updated_at
    assert_equal 0, User.where(email_verified_at: nil).count
  end

  test "keeps existing verification times" do
    run_backfill

    assert_equal Time.utc(2026, 1, 1), users(:alice).reload.email_verified_at
  end
end

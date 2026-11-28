# Step 2 of 2: data migration. Users who signed up before email verification
# existed count as verified, so nothing changes for them (they can keep
# writing articles and comments).
#
# Runs while the previous version still serves (README "Deploying to
# Render"): a user who signs up there after this ran stays unverified, and
# was sent no email; POST /api/v1/me/email_verification sends one.
#
# Writes with update_all, so updated_at is untouched.
class BackfillEmailVerifiedAt < ActiveRecord::Migration[8.1]
  # Standalone model so this migration does not depend on app/models/user.rb,
  # whose validations and callbacks may change later.
  class MigrationUser < ActiveRecord::Base
    self.table_name = "users"
  end

  def up
    MigrationUser.reset_column_information
    MigrationUser.where(email_verified_at: nil).update_all(email_verified_at: Time.current)
  end

  def down
    # Nothing to undo: rolling back AddEmailVerifiedAtToUsers drops the column.
  end
end

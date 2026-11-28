# Step 1 of 2, both in one deploy: NULL means "not verified yet", so the
# column stays nullable for good. BackfillEmailVerifiedAt marks the existing
# users as verified.
class AddEmailVerifiedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :email_verified_at, :datetime
  end
end

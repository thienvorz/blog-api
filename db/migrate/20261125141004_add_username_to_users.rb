# Step 1 of 3: nullable column, so existing rows stay valid until they are
# backfilled by BackfillUsernames. AddUsernameConstraints then adds NOT NULL,
# the case-insensitive unique index and the format check.
class AddUsernameToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :username, :string
  end
end

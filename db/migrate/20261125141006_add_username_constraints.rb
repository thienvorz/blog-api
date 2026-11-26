# Step 3 of 3: now that every row has a username (BackfillUsernames), enforce
# the rules in the database as well as in the model.
class AddUsernameConstraints < ActiveRecord::Migration[8.1]
  def change
    change_column_null :users, :username, false
    add_index :users, "lower(username)", unique: true, name: "index_users_on_lower_username"
    add_check_constraint :users, "username ~ '^[A-Za-z0-9_]{3,30}$'", name: "users_username_format"
  end
end

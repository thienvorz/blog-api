# Copied into every access token as the `ver` claim. Incrementing it (password
# change, "log out everywhere") makes all of the user's access tokens invalid
# at once, without tracking them individually.
class AddTokenVersionToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :token_version, :integer, null: false, default: 0
  end
end

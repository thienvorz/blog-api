# Step 2 of 3: data migration. Gives every user without a username one derived
# from their email prefix ("john.doe@x.com" -> "john_doe"), appending _2, _3, ...
# when that is already taken (case-insensitively), and keeping it within the
# 3-30 character, [A-Za-z0-9_] rules enforced by AddUsernameConstraints.
class BackfillUsernames < ActiveRecord::Migration[8.1]
  MIN_LENGTH = 3
  MAX_LENGTH = 30

  # Standalone model so this migration does not depend on app/models/user.rb,
  # whose validations and callbacks may change later.
  class MigrationUser < ActiveRecord::Base
    self.table_name = "users"
  end

  def up
    MigrationUser.reset_column_information
    taken = MigrationUser.where.not(username: nil).pluck(:username).to_set(&:downcase)

    MigrationUser.where(username: nil).find_each do |user|
      username = unique_username(base_username(user.email), taken)
      taken << username.downcase
      user.update_columns(username: username)
    end
  end

  def down
    # Nothing to undo: rolling back AddUsernameToUsers drops the column.
  end

  private
    def base_username(email)
      base = email.to_s.split("@").first.to_s.gsub(/[^A-Za-z0-9_]/, "_")
      base = "#{base}_user" if base.length < MIN_LENGTH
      base[0, MAX_LENGTH]
    end

    def unique_username(base, taken)
      candidate = base
      counter = 1
      while taken.include?(candidate.downcase)
        counter += 1
        suffix = "_#{counter}"
        candidate = base[0, MAX_LENGTH - suffix.length] + suffix
      end
      candidate
    end
end

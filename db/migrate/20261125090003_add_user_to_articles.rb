require "bcrypt"
require "securerandom"

# Articles created before authentication existed have no author. To make
# articles.user_id NOT NULL without losing data, they are assigned to a
# placeholder "legacy" account whose password is random and never revealed,
# so nobody can log in as it. The articles stay readable; reassign them with
# e.g. `Article.where(user: legacy).update_all(user_id: real_user.id)`.
class AddUserToArticles < ActiveRecord::Migration[8.1]
  LEGACY_EMAIL = "legacy-author@blog.invalid".freeze

  # Migration-local models, so this keeps working if app models change.
  class MigrationUser < ActiveRecord::Base
    self.table_name = "users"
  end

  class MigrationArticle < ActiveRecord::Base
    self.table_name = "articles"
  end

  def up
    # 1. Add the column as nullable so existing rows stay valid.
    add_reference :articles, :user, null: true, foreign_key: true, index: true

    # 2. Backfill ownerless articles.
    MigrationArticle.reset_column_information
    if MigrationArticle.where(user_id: nil).exists?
      legacy = MigrationUser.find_or_create_by!(email: LEGACY_EMAIL) do |user|
        user.password_digest = BCrypt::Password.create(SecureRandom.hex(32))
      end
      MigrationArticle.where(user_id: nil).update_all(user_id: legacy.id)
    end

    # 3. Only now enforce the constraint.
    change_column_null :articles, :user_id, false
  end

  def down
    remove_reference :articles, :user, foreign_key: true, index: true
    # The legacy user (if any) is left in place; it is harmless.
  end
end

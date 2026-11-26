class CreateLikes < ActiveRecord::Migration[8.1]
  def change
    create_table :likes do |t|
      # on_delete: :cascade so the database removes likes with their user or
      # article even when Rails callbacks are skipped (delete_all, raw SQL).
      # No separate user_id index: the unique index below starts with user_id,
      # so it also serves "likes of this user" lookups.
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :article, null: false, foreign_key: { on_delete: :cascade }
      # A like is never updated, so there is no updated_at.
      t.datetime :created_at, null: false

      # One like per user and article. This, not a uniqueness validation, is
      # what makes concurrent identical likes safe (see Like.like!).
      t.index [ :user_id, :article_id ], unique: true
    end
  end
end

class CreateBookmarks < ActiveRecord::Migration[8.1]
  def change
    create_table :bookmarks do |t|
      # on_delete: :cascade so the database removes bookmarks with their user
      # or article even when Rails callbacks are skipped (delete_all, raw SQL).
      # No separate user_id index: both indexes below start with user_id.
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :article, null: false, foreign_key: { on_delete: :cascade }
      # A bookmark is never updated (bookmarking again keeps the original
      # time), so there is no updated_at. Exposed as bookmarked_at.
      t.datetime :created_at, null: false

      # One bookmark per user and article. This, not a uniqueness validation,
      # is what makes concurrent identical bookmarks safe (see Bookmark.bookmark!).
      t.index [ :user_id, :article_id ], unique: true
      # The saved list: a user's bookmarks, newest first (id breaks ties).
      t.index [ :user_id, :created_at, :id ]
    end
  end
end

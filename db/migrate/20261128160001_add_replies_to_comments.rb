class AddRepliesToComments < ActiveRecord::Migration[8.1]
  # All columns are nullable and nothing is backfilled: existing comments are
  # top-level, never edited and not deleted. The version still serving during
  # the deploy ignores the new columns and can't create replies, so this
  # needs a single deploy.
  def change
    change_table :comments, bulk: true do |t|
      # One level of nesting: a reply's parent is always a top-level comment.
      # on_delete: :cascade so the database removes a thread's replies with
      # their parent, also when callbacks are skipped (an article's
      # dependent: :destroy may delete the parent first).
      t.references :parent, foreign_key: { to_table: :comments, on_delete: :cascade }
      # The author of the reply that was answered, for "@username" in a reply
      # to a reply (whose parent becomes the top-level comment). Indexed for
      # the nullify when that user is deleted.
      t.references :reply_to_user, foreign_key: { to_table: :users, on_delete: :nullify }
      # Set when the author changes the body; updated_at also moves on soft
      # deletes, so it can't drive an "edited" label.
      t.datetime :edited_at
      # Soft delete: a comment with replies stays as a placeholder (body
      # cleared) so its replies keep their thread.
      t.datetime :deleted_at
    end
  end
end

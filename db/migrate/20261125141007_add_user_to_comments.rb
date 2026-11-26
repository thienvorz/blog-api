# Comments written from now on belong to the signed-in user who posted them, so
# they can show the commenter's username and avatar. Existing comments only
# have the free-text `commenter`, so the column is nullable; deleting a user
# keeps their comments on other people's articles but unlinks them.
class AddUserToComments < ActiveRecord::Migration[8.1]
  def change
    add_reference :comments, :user, null: true, foreign_key: { on_delete: :nullify }
  end
end

# The database-backed bearer tokens are replaced by JWT access tokens and
# rotating refresh tokens (refresh_tokens). Existing tokens simply stop
# working; clients log in again. The block keeps the migration reversible.
class DropApiTokens < ActiveRecord::Migration[8.1]
  def change
    drop_table :api_tokens do |t|
      t.references :user, null: false, foreign_key: true
      t.string :token_digest, null: false, index: { unique: true }
      t.datetime :expires_at, null: false, index: true

      t.timestamps
    end
  end
end

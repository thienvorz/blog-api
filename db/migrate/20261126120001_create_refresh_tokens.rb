# Rotating refresh tokens. Each login starts a family (family_id, which is also
# the access token's `sid` claim); every refresh revokes the used token and adds
# a child (parent_id) to the same family. Only a SHA-256 digest of the token is
# stored, so a database dump does not expose usable tokens.
class CreateRefreshTokens < ActiveRecord::Migration[8.1]
  def change
    create_table :refresh_tokens do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.string :token_digest, null: false
      t.uuid :family_id, null: false
      # Pruning old rows must not break the chain, so the link is nullified.
      t.references :parent, foreign_key: { to_table: :refresh_tokens, on_delete: :nullify }
      t.datetime :expires_at, null: false
      t.datetime :revoked_at

      t.timestamps
    end
    add_index :refresh_tokens, :token_digest, unique: true
    add_index :refresh_tokens, :family_id
    add_index :refresh_tokens, :expires_at
  end
end

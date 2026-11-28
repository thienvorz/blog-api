class User < ApplicationRecord
  include ImageAttachment

  USERNAME_FORMAT = /\A[A-Za-z0-9_]+\z/

  has_secure_password

  has_many :articles, dependent: :destroy
  has_many :comments, dependent: :nullify
  # Likes the user gave (on anyone's articles). The foreign key also cascades.
  # delete_all skips the counter cache, so uncount_likes runs first (prepend).
  has_many :likes, dependent: :delete_all
  before_destroy :uncount_likes, prepend: true
  # Articles the user saved for later. No `dependent:`: there is no counter to
  # fix, so the foreign-key cascade removes them with the user's own DELETE.
  has_many :bookmarks
  has_many :refresh_tokens, dependent: :delete_all

  has_one_attached_image :avatar, variants: {
    thumb: { resize_to_fill: [ 128, 128 ] },
    tiny: { resize_to_fill: [ 40, 40 ] } # next to comments
  }

  normalizes :email, with: ->(email) { email.strip.downcase }
  # Case is kept for display; uniqueness ignores it (unique index on lower(username)).
  normalizes :username, with: ->(username) { username.strip }

  validates :email, presence: true,
                    uniqueness: true,
                    format: { with: URI::MailTo::EMAIL_REGEXP, allow_blank: true }
  validates :username, presence: true,
                       length: { in: 3..30, allow_blank: true },
                       format: { with: USERNAME_FORMAT, message: "may only contain letters, digits and underscores", allow_blank: true },
                       uniqueness: { case_sensitive: false }
  validates :password, length: { minimum: 8 }, allow_nil: true

  # Case-insensitive lookup; uses index_users_on_lower_username.
  def self.find_by_username!(username)
    find_by!("lower(username) = ?", username.to_s.downcase)
  end

  # Signs the user out everywhere: every access token fails at once (its `ver`
  # claim no longer matches) and every refresh token is revoked. Used by
  # "log out everywhere" and after a password change.
  def revoke_all_sessions!
    transaction do
      increment!(:token_version) # atomic: UPDATE ... SET token_version = token_version + 1
      refresh_tokens.revoke_all
    end
  end

  private
    # One UPDATE for every article the user liked, instead of loading and
    # destroying each like (one SELECT plus a DELETE and an UPDATE per like).
    def uncount_likes
      Article.where(id: likes.select(:article_id)).update_all("likes_count = likes_count - 1")
    end
end

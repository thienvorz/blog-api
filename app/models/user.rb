class User < ApplicationRecord
  include ImageAttachment

  USERNAME_FORMAT = /\A[A-Za-z0-9_]+\z/

  PASSWORD_RESET_TOKEN_TTL = 15.minutes
  EMAIL_VERIFICATION_TOKEN_TTL = 24.hours

  # reset_token: false, because Rails' own :password_reset token covers only
  # the password; ours (below) is also tied to the email.
  has_secure_password reset_token: false

  # Signed tokens (generates_token_for): stateless, nothing stored. A token is
  # valid until it expires and while the values in its block are unchanged.
  #
  # Signed, not encrypted: anyone holding a token can base64-decode its
  # payload, and tokens travel in URLs (browser history, proxy logs). So the
  # blocks return a keyed fingerprint (#token_fingerprint) instead of the
  # values themselves; the payload shows only the user id.
  #
  # Password reset: any password change (a reset included) changes the salt,
  # so a token works once, and an email change also invalidates it (the link
  # went to the old address).
  generates_token_for :password_reset, expires_in: PASSWORD_RESET_TOKEN_TTL do
    token_fingerprint(password_salt, email)
  end

  # Email verification: tied to the address it was sent to, and single-use
  # because verifying flips email_verified?.
  generates_token_for :email_verification, expires_in: EMAIL_VERIFICATION_TOKEN_TTL do
    token_fingerprint(email, email_verified?)
  end

  # HMAC key for #token_fingerprint, derived from secret_key_base.
  def self.token_fingerprint_key
    @token_fingerprint_key ||= Rails.application.key_generator.generate_key("user token fingerprint", 32)
  end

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
  # A new address hasn't been verified, whatever the old one was.
  before_save :clear_email_verification, if: :clears_email_verification?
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

  def email_verified?
    email_verified_at.present?
  end

  # Marks the current email as verified. A no-op when it already is, so the
  # first verification time is kept.
  def verify_email!
    update!(email_verified_at: Time.current) unless email_verified?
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
    # The values a token depends on, as an opaque HMAC-SHA256: the token stays
    # valid exactly while they are unchanged, without revealing them.
    def token_fingerprint(*values)
      OpenSSL::HMAC.hexdigest("SHA256", self.class.token_fingerprint_key, values.to_json)
    end

    # Only for an existing user whose email changes, and not when the same
    # save sets email_verified_at itself.
    def clears_email_verification?
      persisted? && will_save_change_to_email? && !will_save_change_to_email_verified_at?
    end

    def clear_email_verification
      self.email_verified_at = nil
    end

    # One UPDATE for every article the user liked, instead of loading and
    # destroying each like (one SELECT plus a DELETE and an UPDATE per like).
    def uncount_likes
      Article.where(id: likes.select(:article_id)).update_all("likes_count = likes_count - 1")
    end
end

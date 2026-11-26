# Long-lived, single-use refresh token, sent only in an httpOnly cookie.
#
# Each login starts a family (family_id, also the access token's `sid`).
# Every refresh revokes the token it used and issues a child in the same
# family, so a token works exactly once. A revoked token that comes back means
# someone kept a copy: the legitimate client and an attacker can't be told
# apart, so the whole family is revoked and both have to log in again.
#
# Only a SHA-256 digest is stored, so a leaked database dump does not expose
# usable tokens. The plaintext is available via #token only on the instance
# returned by .issue! or .rotate.
#
# A session is active while its family has a token that is neither revoked
# nor expired (see AccessToken.authenticate).
class RefreshToken < ApplicationRecord
  belongs_to :user
  belongs_to :parent, class_name: "RefreshToken", optional: true

  attr_reader :token

  scope :active, -> { where(revoked_at: nil).where(arel_table[:expires_at].gt(Time.current)) }

  class << self
    def ttl
      Rails.configuration.x.auth.refresh_token_ttl
    end

    def digest(plaintext)
      OpenSSL::Digest::SHA256.hexdigest(plaintext.to_s)
    end

    # A new token. Without +family_id+ it starts a new session.
    def issue!(user, family_id: SecureRandom.uuid, parent: nil)
      plaintext = SecureRandom.urlsafe_base64(32)
      create!(user: user, family_id: family_id, parent: parent,
              token_digest: digest(plaintext), expires_at: ttl.from_now).tap do |refresh_token|
        refresh_token.instance_variable_set(:@token, plaintext)
      end
    end

    # Exchanges +plaintext+ for a new token in the same family and returns it
    # (with #token set). Returns nil if the token is unknown or expired, and
    # also nil if it was already revoked, in which case the whole family is
    # revoked as well (reuse detection).
    #
    # The row lock (SELECT ... FOR UPDATE) serializes concurrent rotations of
    # the same token: the second waits, then sees it revoked, which counts as
    # reuse. Clients must therefore never refresh twice in parallel.
    def rotate(plaintext)
      return unless plaintext.is_a?(String) && plaintext.present?

      transaction do
        current = lock.find_by(token_digest: digest(plaintext))

        if current.nil?
          nil
        elsif current.revoked?
          revoke_family(current.family_id)
          Rails.logger.warn("Refresh token reuse: revoked token family #{current.family_id} of user #{current.user_id}")
          nil
        elsif current.expired?
          nil
        else
          current.update!(revoked_at: Time.current)
          issue!(current.user, family_id: current.family_id, parent: current)
        end
      end
    end

    # Logout: revokes the session (whole family) +plaintext+ belongs to.
    # Returns whether the token was known.
    def revoke_session(plaintext)
      return false unless plaintext.is_a?(String) && plaintext.present?

      refresh_token = find_by(token_digest: digest(plaintext))
      revoke_family(refresh_token.family_id) if refresh_token
      refresh_token.present?
    end

    def revoke_family(family_id)
      where(family_id: family_id).revoke_all
    end

    # Revokes every not-yet-revoked token in the current scope.
    def revoke_all
      now = Time.current
      where(revoked_at: nil).update_all(revoked_at: now, updated_at: now)
    end
  end

  def revoked?
    revoked_at.present?
  end

  def expired?
    expires_at <= Time.current
  end
end

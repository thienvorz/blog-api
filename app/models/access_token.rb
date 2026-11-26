# Short-lived JWT access token, sent as "Authorization: Bearer <token>".
#
# Signed with HS256 and a dedicated secret (config/initializers/auth.rb).
# Verification pins the algorithm, so "none", RS256 and other HMAC variants are
# rejected, and checks exp, iat, iss, aud and that every claim is present.
#
# A valid signature is not enough. #authenticate also checks in the database that:
# - the user still exists and `ver` equals users.token_version. Changing the
#   password or "log out everywhere" increments it, so every older token fails;
# - the session `sid` (the refresh-token family) is still active. Logout
#   revokes the family, so its access tokens stop working immediately too.
class AccessToken
  ALGORITHM = "HS256"
  # RFC 7518 §3.2: the HS256 key must be at least as long as the hash output.
  MIN_SECRET_BYTES = 32
  REQUIRED_CLAIMS = %w[sub exp iat iss aud jti ver sid].freeze

  USER_ID_FORMAT = /\A[1-9][0-9]{0,18}\z/
  UUID_FORMAT = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

  Claims = Data.define(:user_id, :version, :session_id)

  class << self
    def ttl
      config.access_token_ttl
    end

    # A signed token for +user+ in the session +session_id+ (a RefreshToken#family_id).
    def encode(user, session_id:)
      now = Time.current
      payload = {
        sub: user.id.to_s, # RFC 7519: sub is a string
        iss: config.issuer,
        aud: config.audience,
        iat: now.to_i,
        exp: (now + ttl).to_i,
        jti: SecureRandom.uuid,
        ver: user.token_version,
        sid: session_id
      }
      JWT.encode(payload, secret, ALGORITHM)
    end

    # The Claims of a correctly signed, unexpired token for this API, or nil.
    # Does not touch the database; see #authenticate.
    def decode(token)
      return unless token.is_a?(String) && token.present?

      payload, _header = JWT.decode(token, secret, true, {
        algorithm: ALGORITHM,
        verify_expiration: true,
        verify_iat: true,
        iss: config.issuer,
        verify_iss: true,
        aud: config.audience,
        verify_aud: true,
        required_claims: REQUIRED_CLAIMS
      })
      claims_from(payload)
    rescue JWT::DecodeError
      nil
    end

    # The User the token belongs to, or nil if the token is invalid, the user
    # is gone, the token version is stale or the session was revoked. One query.
    def authenticate(token)
      claims = decode(token) or return

      User.where(id: claims.user_id, token_version: claims.version)
          .where(id: RefreshToken.active.where(family_id: claims.session_id).select(:user_id))
          .first
    end

    private
      def config
        Rails.configuration.x.auth
      end

      def secret
        key = config.access_token_secret
        if key.blank? || key.bytesize < MIN_SECRET_BYTES
          raise "JWT secret missing or shorter than #{MIN_SECRET_BYTES} bytes: set jwt.access_token_secret in the Rails credentials"
        end

        key
      end

      # The signature is valid, so these come from us, but check the types
      # anyway rather than pass unexpected values on to queries.
      def claims_from(payload)
        user_id, version, session_id = payload.values_at("sub", "ver", "sid")
        return unless user_id.is_a?(String) && USER_ID_FORMAT.match?(user_id)
        return unless version.is_a?(Integer) && version >= 0
        return unless session_id.is_a?(String) && UUID_FORMAT.match?(session_id)

        Claims.new(user_id: user_id.to_i, version: version, session_id: session_id)
      end
  end
end

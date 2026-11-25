# Database-backed bearer token. Only a SHA-256 digest is persisted, so a leaked
# database dump does not expose usable tokens. The plaintext is available via
# #token only on the instance returned by ApiToken.issue!.
class ApiToken < ApplicationRecord
  TTL = 30.days

  belongs_to :user

  attr_reader :token

  scope :active, -> { where("expires_at > ?", Time.current) }

  def self.digest(plaintext)
    OpenSSL::Digest::SHA256.hexdigest(plaintext.to_s)
  end

  def self.issue!(user, ttl: TTL)
    plaintext = SecureRandom.urlsafe_base64(32)
    create!(user: user, token_digest: digest(plaintext), expires_at: ttl.from_now).tap do |api_token|
      api_token.instance_variable_set(:@token, plaintext)
    end
  end

  # Returns the active token matching +plaintext+, or nil.
  def self.authenticate(plaintext)
    return if plaintext.blank?

    active.includes(:user).find_by(token_digest: digest(plaintext))
  end
end

class Article < ApplicationRecord
  include Visible
  include ImageAttachment

  belongs_to :user
  has_many :comments, dependent: :destroy

  has_one_attached_image :cover_image, variants: {
    card: { resize_to_fill: [ 800, 450 ] },   # 16:9 crop for list cards
    detail: { resize_to_limit: [ 1600, 900 ] } # uncropped, for the article page
  }

  # The body is raw Markdown, stored exactly as typed and never rendered here.
  BODY_LENGTH = 10..50_000

  validates :title, presence: true
  validates :body, presence: true, length: { minimum: BODY_LENGTH.min, maximum: BODY_LENGTH.max }

  # Everyone sees public articles; a signed-in user also sees all of their own
  # (private and archived included).
  scope :visible_to, ->(user) {
    user ? publicly_visible.or(where(user_id: user.id)) : publicly_visible
  }

  # Everything ArticleSerializer touches, to avoid N+1 queries in lists.
  scope :with_serialized_associations, -> {
    with_attached_cover_image.includes(user: { avatar_attachment: :blob })
  }

  def authored_by?(user)
    user.present? && user_id == user.id
  end
end

class Article < ApplicationRecord
  include Visible

  belongs_to :user
  has_many :comments, dependent: :destroy

  validates :title, presence: true
  validates :body, presence: true, length: { minimum: 10 }

  # Everyone sees public articles; a signed-in user also sees all of their own
  # (private and archived included).
  scope :visible_to, ->(user) {
    user ? publicly_visible.or(where(user_id: user.id)) : publicly_visible
  }

  def authored_by?(user)
    user.present? && user_id == user.id
  end
end

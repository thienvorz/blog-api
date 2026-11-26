class Comment < ApplicationRecord
  include Visible

  belongs_to :article
  # The signed-in user who posted it. Optional: comments created before
  # comments were linked to users only have the free-text `commenter`.
  belongs_to :user, optional: true

  # The display name defaults to the author's username.
  before_validation { self.commenter = user.username if commenter.blank? && user }

  validates :commenter, presence: true
  validates :body, presence: true
end

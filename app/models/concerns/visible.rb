module Visible
  extend ActiveSupport::Concern

  VALID_STATUSES = %w[public private archived].freeze

  included do
    validates :status, inclusion: { in: VALID_STATUSES }

    scope :publicly_visible, -> { where(status: "public") }
    scope :not_archived, -> { where.not(status: "archived") }
  end

  class_methods do
    def public_count
      publicly_visible.count
    end
  end

  def archived?
    status == "archived"
  end
end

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

  # articles.comments_count counts PUBLIC comments only: the comments everyone
  # but the article's author sees, so the number on a list card never reveals
  # that hidden comments exist. counter_cache can't filter, so these callbacks
  # do the same job with Article.update_counters (an atomic
  # `SET comments_count = comments_count + n`), inside the save's transaction.
  # Like counter_cache, they are skipped by delete_all / update_all / raw SQL.
  after_create { adjust_comments_count(article_id, 1) if counted?(status) }
  after_update :recount_after_update

  private
    def counted?(status)
      status == "public"
    end

    def adjust_comments_count(article_id, by)
      Article.update_counters(article_id, comments_count: by)
    end

    # A status change in or out of "public", or a move to another article.
    def recount_after_update
      return unless saved_change_to_status? || saved_change_to_article_id?

      adjust_comments_count(attribute_before_last_save(:article_id), -1) if counted?(attribute_before_last_save(:status))
      adjust_comments_count(article_id, 1) if counted?(status)
    end

    # Decrements where Rails' own counter_cache does (ActiveRecord::CounterCache
    # overrides this same private method), rather than in after_destroy:
    # - only when this DELETE removed the row, so two concurrent deletes of the
    #   same comment decrement once (after_destroy runs even for 0 rows);
    # - not when the article itself is being destroyed (dependent: :destroy),
    #   which would be one pointless UPDATE per comment.
    # test/models/comment_test.rb covers both, so a Rails change here fails loudly.
    def destroy_row
      affected_rows = super

      if affected_rows > 0 && counted?(attribute_in_database(:status)) && destroyed_by_association&.foreign_key.to_s != "article_id"
        adjust_comments_count(article_id, -1)
      end

      affected_rows
    end
end

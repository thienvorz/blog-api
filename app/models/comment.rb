class Comment < ApplicationRecord
  include Visible

  belongs_to :article
  # The signed-in user who posted it. Optional: comments created before
  # comments were linked to users only have the free-text `commenter`.
  belongs_to :user, optional: true

  # Replies: one level of nesting, so a parent is always a top-level comment
  # (see #attach_to_thread). No dependent: on :replies. The foreign key
  # cascades, and a comment with replies is soft-deleted instead of destroyed.
  belongs_to :parent, class_name: "Comment", optional: true, inverse_of: :replies
  has_many :replies, class_name: "Comment", foreign_key: :parent_id, inverse_of: :parent
  # In a reply to a reply: that reply's author, for "@username". The FK
  # nullifies it when the user is deleted.
  belongs_to :reply_to_user, class_name: "User", optional: true

  scope :top_level, -> { where(parent_id: nil) }
  # What articles.comments_count counts (see counted? below).
  scope :counted, -> { publicly_visible.where(deleted_at: nil) }

  # The display name defaults to the author's username.
  before_validation { self.commenter = user.username if commenter.blank? && user }
  before_validation :attach_to_thread, on: :create

  validates :commenter, presence: true
  # A soft-deleted placeholder has no body.
  validates :body, presence: true, unless: :deleted?
  validate :parent_in_same_article_and_top_level, if: :parent
  validate :replied_to_comment_not_deleted, on: :create

  # articles.comments_count counts PUBLIC, NOT DELETED comments, replies
  # included: the comments everyone but the article's author sees, so the
  # number on a list card never reveals that hidden comments exist.
  # counter_cache can't filter, so these callbacks do the same job with
  # Article.update_counters (an atomic `SET comments_count = comments_count + n`),
  # inside the save's transaction. Like counter_cache, they are skipped by
  # delete_all / update_all / raw SQL.
  after_create { adjust_comments_count(article_id, 1) if counted?(status, deleted_at) }
  after_update :recount_after_update

  # A comment id in a URL: a positive integer of up to 19 digits (bigint),
  # nothing else. Unlike Article::PARAM_FORMAT there is no slug part.
  PARAM_FORMAT = /\A[1-9][0-9]{0,18}\z/

  # Finds a comment by a URL param. Call it on a scope (@article.comments).
  # Raises RecordNotFound (404 errors.comment) for a malformed param ("7abc",
  # "07", "0", "abc") without querying. Never use find(params[:id]) or to_i:
  # the integer cast reads "7abc" as 7.
  def self.find_by_param!(param)
    id = param.to_s
    raise ActiveRecord::RecordNotFound.new("Couldn't find Comment: malformed id", name) unless PARAM_FORMAT.match?(id)

    find(id)
  end

  def deleted?
    deleted_at.present?
  end

  def authored_by?(user)
    user.present? && user_id == user.id
  end

  # The author's edit (PATCH .../comments/:id): only the body changes, and
  # edited_at moves only when the text really does. A deleted placeholder
  # can't be edited (its text is gone; an edit would bring text back). Runs
  # under a row lock and re-reads the row, so an edit racing a soft delete
  # can't write a body onto the placeholder. Returns whether it saved; see
  # errors otherwise.
  def edit(new_body)
    with_lock do
      if deleted?
        errors.add(:base, "A deleted comment can't be edited")
        next false
      end

      self.body = new_body
      self.edited_at = Time.current if will_save_change_to_body?
      save
    end
  end

  # Deletes the comment the way the API does (DELETE .../comments/:id):
  # - with replies: soft delete (see #soft_delete!), the replies stay;
  # - without: a hard delete, and when it was the last reply of a deleted
  #   placeholder, the placeholder goes too.
  # Locks the parent (if any) and then the comment, the same order for every
  # caller, so concurrent deletes in a thread serialize: the last reply's
  # delete always sees the others gone and purges the placeholder. A reply
  # being created meanwhile holds a key lock on its parent, so the lock
  # waits for it and the reply check then sees it. Raises RecordNotFound if
  # the comment was already destroyed.
  def remove!
    transaction do
      parent&.lock!
      lock!

      if replies.exists?
        soft_delete!
      else
        destroy!
        parent.destroy! if parent&.deleted? && !parent.replies.exists?
      end
    end
  end

  # Turns the comment into a placeholder for its replies: sets deleted_at and
  # clears the body in the database (deleted text is not kept), which takes
  # it out of comments_count. Runs under a row lock and does nothing when the
  # comment is already deleted, so concurrent deletes decrement once.
  # Returns whether this call deleted it.
  def soft_delete!
    with_lock do
      next false if deleted?

      update!(deleted_at: Time.current, body: nil)
      true
    end
  end

  private
    def counted?(status, deleted_at)
      status == "public" && deleted_at.nil?
    end

    def adjust_comments_count(article_id, by)
      Article.update_counters(article_id, comments_count: by)
    end

    # A change in or out of "counted" (status, soft delete), or a move to
    # another article.
    def recount_after_update
      return unless saved_change_to_status? || saved_change_to_deleted_at? || saved_change_to_article_id?

      was_counted = counted?(attribute_before_last_save(:status), attribute_before_last_save(:deleted_at))
      adjust_comments_count(attribute_before_last_save(:article_id), -1) if was_counted
      adjust_comments_count(article_id, 1) if counted?(status, deleted_at)
    end

    # Facebook/YouTube style: replying to a reply joins the same thread. The
    # new comment's parent becomes that reply's parent (the top-level
    # comment), and reply_to_user remembers whom it answered. A direct reply
    # to a top-level comment has no reply_to_user. A reply to a non-public
    # comment takes the thread's status, so a public reply can never sit,
    # counted but invisible, under a hidden parent.
    def attach_to_thread
      return unless parent

      @replied_to = parent
      if parent.parent
        self.reply_to_user = parent.user
        self.parent = parent.parent
      end
      self.status = parent.status unless parent.status == "public"
    end

    def parent_in_same_article_and_top_level
      errors.add(:parent, "must be a comment on the same article") if parent.article_id != article_id
      errors.add(:parent, "must be a top-level comment") if parent.parent_id
      errors.add(:parent, "can't be the comment itself") if persisted? && parent_id == id
    end

    # Only a top-level placeholder is ever deleted. A reply to another reply
    # in its thread is fine; a direct reply to the placeholder is not.
    def replied_to_comment_not_deleted
      errors.add(:parent, "has been deleted") if @replied_to&.deleted?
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

      if affected_rows > 0 && counted?(attribute_in_database(:status), attribute_in_database(:deleted_at)) &&
         destroyed_by_association&.foreign_key.to_s != "article_id"
        adjust_comments_count(article_id, -1)
      end

      affected_rows
    end
end

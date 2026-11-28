# A user's private "save for later" mark on an article. Unlike a Like it is
# never counted or shown to anyone else, so there is no counter cache.
class Bookmark < ApplicationRecord
  belongs_to :user
  belongs_to :article

  # There is deliberately no `validates :article_id, uniqueness:`: it would
  # cost a SELECT and still be racy. The unique index on [user_id, article_id]
  # is the real guarantee (same reasoning as Like).

  # Bookmarks +article+ for +user+, idempotently. Returns the Bookmark.
  #
  # Inserts first and treats a unique-index violation as "already bookmarked",
  # so a repeat bookmark and a concurrent identical request that lost the race
  # take the same path. The existing row is returned unchanged, so bookmarking
  # again keeps the original created_at (the saved list doesn't reorder). The
  # savepoint (requires_new) keeps the failed INSERT from aborting a
  # surrounding transaction, so the find_by! afterwards still works inside one.
  def self.bookmark!(user, article)
    transaction(requires_new: true) { create!(user: user, article: article) }
  rescue ActiveRecord::RecordNotUnique
    find_by!(user: user, article: article)
  end

  # Removes +user+'s bookmark of +article+ if there is one (a no-op otherwise).
  # One DELETE: with no counter cache there are no callbacks to run.
  def self.unbookmark!(user, article)
    where(user: user, article: article).delete_all
  end
end

class Like < ApplicationRecord
  belongs_to :user
  # Keeps articles.likes_count up to date: +1 in the same transaction as each
  # INSERT and -1 for each DELETE that actually removed a row, so a failed
  # duplicate insert or two concurrent unlikes don't skew it. Skipped by
  # delete_all and the foreign-key cascade; see User#uncount_likes.
  belongs_to :article, counter_cache: true

  # There is deliberately no `validates :article_id, uniqueness:`. It would cost
  # a SELECT per like and still be racy: two identical requests can both pass
  # the check before either inserts. The unique index on [user_id, article_id]
  # is the real guarantee.

  # Likes +article+ for +user+, idempotently. Returns the Like.
  #
  # Inserts first and treats a unique-index violation as "already liked", so a
  # repeat like and a concurrent identical request that lost the race take the
  # same path (there is no gap between a SELECT and the INSERT). The savepoint
  # (requires_new) keeps the failed INSERT from aborting a surrounding
  # transaction, so the find_by! afterwards still works inside one.
  def self.like!(user, article)
    transaction(requires_new: true) { create!(user: user, article: article) }
  rescue ActiveRecord::RecordNotUnique
    find_by!(user: user, article: article)
  end

  # Removes +user+'s like of +article+ if there is one (a no-op otherwise).
  # destroy_all, not delete_all, so model callbacks run.
  def self.unlike!(user, article)
    where(user: user, article: article).destroy_all
  end
end

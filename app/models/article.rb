class Article < ApplicationRecord
  include PgSearch::Model
  include Visible
  include ImageAttachment

  # search_vector is a generated column used only inside SQL by .search. Ignoring
  # it keeps it out of INSERT/UPDATE and, since Rails then lists columns
  # explicitly, out of every SELECT (it can be larger than the body).
  self.ignored_columns += [ "search_vector" ]

  belongs_to :user
  has_many :comments, dependent: :destroy
  # No `dependent:`: the foreign key (on_delete: :cascade) removes them as part
  # of the article's own DELETE. `dependent: :delete_all` would cost a DELETE
  # plus a pointless likes_count UPDATE on the row about to be deleted.
  has_many :likes
  # Also removed by the foreign-key cascade. Bookmarks of an article that
  # became private or archived are kept; the queries hide them from others.
  has_many :bookmarks

  has_one_attached_image :cover_image, variants: {
    card: { resize_to_fill: [ 800, 450 ] },   # 16:9 crop for list cards
    detail: { resize_to_limit: [ 1600, 900 ] } # uncropped, for the article page
  }

  # Images used in the body (see BodyImage): the author's own uploads whose
  # URLs appear in it, kept in sync on every save that changes the body.
  # dependent: :purge_later (the default) purges them with the article, and
  # one dropped from the body is purged after that save. A blob still
  # attached elsewhere survives: the attachments foreign key stops the purge.
  has_many_attached :body_images

  # The body is raw Markdown, stored exactly as typed and never rendered here.
  BODY_LENGTH = 10..50_000

  validates :title, presence: true
  validates :body, presence: true, length: { minimum: BODY_LENGTH.min, maximum: BODY_LENGTH.max }
  validate :body_images_within_limit, if: :body_images_need_sync?
  before_save :attach_body_images, if: :body_images_need_sync?

  # The URL slug, made from the title by Slugger ("hoc-rails-co-ban"). Only for
  # display: articles are found by id, so it is not unique. It follows the
  # title, and old links keep working because the id stays the same. Never set
  # by clients. update_all(title: ...) skips this callback.
  before_validation :assign_slug, if: -> { new_record? || will_save_change_to_title? }

  # Everyone sees public articles; a signed-in user also sees all of their own
  # (private and archived included).
  scope :visible_to, ->(user) {
    user ? publicly_visible.or(where(user_id: user.id)) : publicly_visible
  }

  # The articles +user+ bookmarked and can still see, most recently saved
  # first. visible_to hides other authors' articles that became private or
  # archived (the bookmark rows stay) and keeps all of the user's own. The
  # unique [user_id, article_id] index means the join never repeats an article.
  scope :bookmarked_by, ->(user) {
    visible_to(user)
      .joins(:bookmarks).where(bookmarks: { user_id: user.id })
      .order(Bookmark.arel_table[:created_at].desc, Bookmark.arel_table[:id].desc)
  }

  # Adds the bookmark's created_at as article.bookmarked_at, so the saved list
  # needs no extra query. Lists the article columns one by one like Rails
  # does (search_vector stays out). Apply it after counting: COUNT can't take
  # a multi-column select.
  scope :selecting_bookmarked_at, -> {
    select(*column_names.map { |column| arel_table[column] }, Bookmark.arel_table[:created_at].as("bookmarked_at"))
  }

  # Full-text search over the precomputed, GIN-indexed articles.search_vector
  # (title weight A, body B; see db/migrate/*_add_search_vector_to_articles.rb).
  # Every whitespace-separated term must match, as a prefix ("rai" finds
  # "rails"), ignoring case and accents ("hoc" finds "Học"). pg_search quotes
  # each term as a tsquery literal, so operators like & | ! : in user input
  # are never parsed as tsquery syntax. Ordered by ts_rank, then newest first.
  # `against` only documents the weights: with tsvector_column, pg_search reads
  # the stored column and never builds a tsvector per row.
  pg_search_scope :search,
    against: { title: "A", body: "B" },
    ignoring: :accents,
    using: { tsearch: { dictionary: "simple", prefix: true, tsvector_column: "search_vector" } },
    order_within_rank: "articles.created_at DESC, articles.id DESC"

  # Longer search queries are truncated (after whitespace is normalized).
  SEARCH_QUERY_MAX_LENGTH = 100

  # Normalizes a raw `q` param: Unicode whitespace collapsed and trimmed,
  # capped at SEARCH_QUERY_MAX_LENGTH characters. Returns nil for anything
  # that isn't a non-blank string (absent, empty, whitespace-only, array, hash).
  def self.normalize_search_query(raw)
    return unless raw.is_a?(String)

    raw.squish.first(SEARCH_QUERY_MAX_LENGTH).rstrip.presence
  end

  # Every association ArticleSerializer reads. Image URLs need only the
  # attachment and its blob: not with_attached_*'s variant_records and
  # preview_image, which cost two more queries and are never used here.
  SERIALIZED_ASSOCIATIONS = { user: { avatar_attachment: :blob }, cover_image_attachment: :blob }.freeze

  # For lists. preload runs one `WHERE id IN (...)` query per association,
  # so a page costs the same number of queries for 2 articles or 100.
  #
  # strict_loading (which cascades to the preloaded records) turns a lazy load
  # of an ordinary association, e.g. article.user or user.comments, into a
  # StrictLoadingViolationError in development and tests (production only
  # logs it) instead of quietly becoming one query per article. It does NOT
  # cover Active Storage: has_one_attached declares its associations with
  # strict_loading: false, which overrides the record's setting. A missing
  # image preload is caught by test/integration/list_query_counts_test.rb.
  scope :with_serialized_associations, -> { preload(SERIALIZED_ASSOCIATIONS).strict_loading }

  # For a single article: the same associations in ONE query (LEFT OUTER
  # JOINs) instead of one query each. Fine here because every association is
  # singular (belongs_to/has_one), so the join never multiplies rows.
  scope :with_serialized_associations_joined, -> { eager_load(SERIALIZED_ASSOCIATIONS).strict_loading }

  # A URL param: "<id>" or "<id>-<slug>" (the frontend's "5-hoc-rails-co-ban").
  # Only the leading id counts; the slug part may be stale or anything at all.
  # The id is 1 to 19 digits (bigint) without a leading zero.
  PARAM_FORMAT = /\A([1-9][0-9]{0,18})(?:-|\z)/

  # Finds an article by a URL param (see PARAM_FORMAT). Call it on a scope so
  # the visibility rule applies: Article.visible_to(user).find_by_param!(id).
  # Raises RecordNotFound (404) for a param that doesn't start with an id
  # ("abc", "0-x", "5abc"), without querying. Never use to_i here: "abc".to_i
  # is 0 and "5abc".to_i is 5.
  def self.find_by_param!(param)
    id = PARAM_FORMAT.match(param.to_s)&.captures&.first
    raise ActiveRecord::RecordNotFound.new("Couldn't find Article: malformed id", name) unless id

    find(id)
  end

  # "5-hoc-rails-co-ban": the frontend's URL segment for this article, which
  # find_by_param! reads back. Not to_param: route helpers and the Location
  # header keep the plain id.
  def path_param
    "#{id}-#{slug}"
  end

  def authored_by?(user)
    user.present? && user_id == user.id
  end

  private
    def assign_slug
      self.slug = Slugger.call(title)
    end

    def body_images_need_sync?
      new_record? || will_save_change_to_body?
    end

    # Counts every distinct Active Storage image in the body, the author's own
    # uploads or not, since the frontend displays all of them.
    def body_images_within_limit
      return if BodyImage.blob_ids(body).size <= BodyImage::MAX_PER_ARTICLE

      errors.add(:body, "can contain at most #{BodyImage::MAX_PER_ARTICLE} images")
    end

    def attach_body_images
      blobs = BodyImage.uploaded_blobs(BodyImage.blob_ids(body), user_id)
      current_ids = new_record? ? [] : body_images_blobs.ids
      self.body_images = blobs unless blobs.map(&:id).sort == current_ids.sort
    end
end

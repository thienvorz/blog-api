class AddCounterCachesToArticles < ActiveRecord::Migration[8.1]
  def change
    # A constant default makes ADD COLUMN metadata-only in PostgreSQL 11+ (no
    # table rewrite), and every existing row reads as 0 immediately.
    add_column :articles, :likes_count, :integer, null: false, default: 0
    # Public comments only (see Comment): the count everyone but the author sees.
    add_column :articles, :comments_count, :integer, null: false, default: 0

    # Backfill with one UPDATE per column: count per article in a single
    # GROUP BY pass and join it back, instead of one COUNT(*) per article from
    # Ruby. Articles with nothing to count keep the default 0.
    up_only do
      execute <<~SQL
        UPDATE articles
        SET likes_count = counts.n
        FROM (SELECT article_id, COUNT(*) AS n FROM likes GROUP BY article_id) AS counts
        WHERE counts.article_id = articles.id
      SQL

      execute <<~SQL
        UPDATE articles
        SET comments_count = counts.n
        FROM (SELECT article_id, COUNT(*) AS n FROM comments WHERE status = 'public' GROUP BY article_id) AS counts
        WHERE counts.article_id = articles.id
      SQL
    end
  end
end
